"""Exercise compiled Intel Mach-O code with Linux implementations of its imports.

Run on Linux x64. This checks generated application code and the C ABI boundary.
The loader, signing policy, and libSystem still require a macOS test.
"""

import ctypes as c
import hashlib
import mmap
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile
import time

from check_macos_macho import check_signature


def run(path: Path, arguments: list[str], extra_imports: dict | None = None) -> int:
    """Load the test application's position-independent segments and call entry."""
    blob = path.read_bytes()
    assert struct.unpack_from("<3I", blob) == (0xFEEDFACF, 0x01000007, 3)
    cursor = 32
    segments = {}
    text_sections = {}
    commands = {}
    for _ in range(struct.unpack_from("<I", blob, 16)[0]):
        op, size = struct.unpack_from("<2I", blob, cursor)
        if op == 25:
            name, vmaddr, _, offset, length = struct.unpack_from("<16s4Q", blob, cursor + 8)
            segments[name.rstrip(b"\0")] = (vmaddr, offset, length)
            if name.rstrip(b"\0") == b"__TEXT":
                count, = struct.unpack_from("<I", blob, cursor + 64)
                for i in range(count):
                    start = cursor + 72 + i * 80
                    name, _, _, length, offset = struct.unpack_from("<16s16s2QI", blob, start)
                    text_sections[name.rstrip(b"\0")] = (offset, length)
        else:
            commands[op] = cursor
        cursor += size
    text_vm, text_offset, text_size = segments[b"__TEXT"]
    data_vm, data_offset, data_size = segments[b"__DATA"]
    data_relative = data_vm - text_vm
    entry_offset, = struct.unpack_from("<Q", blob, commands[0x80000028] + 8)
    signature_offset, signature_size = struct.unpack_from("<2I", blob, commands[29] + 8)
    check_signature(blob, signature_offset, signature_size, text_size)
    assert text_offset == 0 and 0 < entry_offset < text_size == data_offset <= data_relative
    const_start, const_size = text_sections[b"__const"]
    code_start, code_size = text_sections[b"__text"]
    assert const_start + const_size <= code_start <= entry_offset < code_start + code_size

    libc = c.CDLL(None, use_errno=True)
    libc.mmap.restype = c.c_void_p
    libc.lseek.restype = c.c_int64
    libc.read.restype = c.c_ssize_t
    libc.write.restype = c.c_ssize_t
    errno_slot = c.c_int()

    def open_file(name: bytes, flags: int, mode: int) -> int:
        assert flags in (0, 0x601)
        host_flags = os.O_RDONLY if flags == 0 else os.O_WRONLY | os.O_CREAT | os.O_TRUNC
        return libc.open(name, host_flags, mode)

    def map_memory(address: int, size: int, prot: int, flags: int, fd: int, offset: int) -> int:
        assert flags == 0x1002
        return libc.mmap(
            c.c_void_p(address), c.c_size_t(size), prot, mmap.MAP_PRIVATE | mmap.MAP_ANONYMOUS,
            fd, c.c_int64(offset),
        )

    def error() -> int:
        errno_slot.value = c.get_errno()
        return c.addressof(errno_slot)

    def clock_gettime(clock_id: int, result: int) -> int:
        assert clock_id == 6
        return libc.clock_gettime(time.CLOCK_MONOTONIC, c.c_void_p(result))

    def unsupported_process_helper() -> int:
        os.write(2, b"this probe cannot call a Darwin process helper\n")
        os._exit(122)

    # Darwin passes an opaque context address to CommonCrypto.
    digests = {}

    def digest_init(ctx):
        digests[ctx] = hashlib.sha256()
        return 1

    def digest_update(ctx, data, size):
        digests[ctx].update(c.string_at(data, size))
        return 1

    def digest_final(out, ctx):
        c.memmove(out, digests.pop(ctx).digest(), 32)
        return 1

    overrides = {
        "_CC_SHA256_Init": c.CFUNCTYPE(c.c_int, c.c_void_p)(digest_init),
        "_CC_SHA256_Update": c.CFUNCTYPE(c.c_int, c.c_void_p, c.c_void_p, c.c_uint32)(digest_update),
        "_CC_SHA256_Final": c.CFUNCTYPE(c.c_int, c.c_void_p, c.c_void_p)(digest_final),
        "__NSGetExecutablePath": c.CFUNCTYPE(c.c_int)(unsupported_process_helper),
        "__NSGetEnviron": c.CFUNCTYPE(c.c_int)(unsupported_process_helper),
        "_open": c.CFUNCTYPE(c.c_int, c.c_char_p, c.c_int, c.c_int)(open_file),
        "_mmap": c.CFUNCTYPE(c.c_void_p, c.c_void_p, c.c_size_t, c.c_int, c.c_int, c.c_int, c.c_int64)(map_memory),
        "___error": c.CFUNCTYPE(c.c_void_p)(error),
        "_clock_gettime": c.CFUNCTYPE(c.c_int, c.c_int, c.c_void_p)(clock_gettime),
    }
    if extra_imports:
        overrides.update(extra_imports)
    symoff, syms, stroff, strsize = struct.unpack_from("<4I", blob, commands[2] + 8)
    strings = blob[stroff : stroff + strsize]
    imports = []
    for i in range(syms):
        start, = struct.unpack_from("<I", blob, symoff + i * 16)
        name = strings[start : strings.index(b"\0", start)].decode("ascii")
        assert name.startswith("_")
        imports.append(overrides[name] if name in overrides else getattr(libc, name[1:]))
    with mmap.mmap(-1, data_relative + data_size, prot=mmap.PROT_READ | mmap.PROT_WRITE) as image:
        image.write(blob[:text_size])
        image.seek(data_relative)
        image.write(blob[data_offset : data_offset + data_size])
        address = c.addressof(c.c_char.from_buffer(image))
        for i, callback in enumerate(imports):
            c.c_void_p.from_address(address + data_relative + i * 8).value = c.cast(callback, c.c_void_p).value
        assert libc.mprotect(c.c_void_p(address), c.c_size_t(text_size), mmap.PROT_READ | mmap.PROT_EXEC) == 0
        entry = c.CFUNCTYPE(c.c_int, c.c_int, c.POINTER(c.c_char_p))(address + entry_offset)
        encoded = [os.fsencode(arg) for arg in [str(path), *arguments]]
        argv = (c.c_char_p * (len(encoded) + 1))(*encoded, None)
        return entry(len(encoded), argv)


def check_self_host(seed: Path, scratch: Path) -> None:
    """Run two Intel compiler builds with Linux C shims and compare all stages."""
    source = Path(__file__).resolve().parents[1]
    modules = source.parents[2] / ".scratch" / "new-repos"
    paths = [source]
    paths.extend(source / name for name in ("pipeline", "native", "interp", "lexer", "parser", "rt"))
    paths.extend(modules / name for name in (
        "tigr-pe", "tigr-bytesutil", "tigr-sha256", "tigr-checksums", "Tigr-Graph",
    ))
    args = [f"--path={path}" for path in paths if path.is_dir()]
    launch = [sys.executable, "-B", __file__]
    with tempfile.TemporaryDirectory(prefix="tigr-intel-bootstrap-", dir=scratch) as tmp:
        work = Path(tmp)
        answer = work / "answer.tg"
        answer.write_text("print(6 * 7)\n", encoding="utf-8")
        assert subprocess.check_output([*launch, seed, "run", answer]) == b"42\n"
        stage = seed
        for name in ("stage2", "stage3"):
            output = work / name
            subprocess.run([
                *launch, stage, "__bootstrap-macos-x64", "--host-compiler",
                *args, source / "tigrc.tg", output,
            ], check=True)
            assert output.stat().st_mode & stat.S_IXUSR, f"{name} was not executable"
            assert output.read_bytes() == stage.read_bytes(), f"{name} differs from {stage.name}"
            stage = output
    print("PASS Intel Mach-O compiler entry, VM and byte-identical stages with Linux C shims")


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--self-host":
        check_self_host(Path(sys.argv[2]), Path(sys.argv[3]))
    elif len(sys.argv) >= 2 and sys.argv[1] != "--self-host":
        sys.exit(run(Path(sys.argv[1]), sys.argv[2:]))
    else:
        sys.exit("usage: check_macos_x64_source.py [--self-host MACHO_SEED SCRATCH | MACHO [ARG ...]]")
