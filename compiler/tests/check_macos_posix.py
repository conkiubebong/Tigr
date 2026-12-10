"""Exercise generated Intel POSIX adapters under the Linux x64 C ABI.

Test functions fill the libSystem slots to observe registers and return values.
This harness does not exercise dyld or macOS system libraries.
"""

import ctypes
import mmap
import struct
import sys
from pathlib import Path


WORD = ctypes.c_int64
ARGS = (WORD,) * 6


def check(path: Path) -> None:
    """Check Darwin flags, errno conversion, and large and signed return values."""
    page = 4096
    text, data = page, 2 * page
    blob = path.read_bytes()
    offsets = struct.unpack_from("<8I", blob, data + 9 * 8)
    with mmap.mmap(-1, 3 * page, prot=mmap.PROT_READ | mmap.PROT_WRITE) as image:
        image.write(blob[: 3 * page])
        base = ctypes.addressof(ctypes.c_char.from_buffer(image))
        calls: list[tuple[int, ...]] = []
        errno = ctypes.c_int(4)

        def record(result: int):
            def callback(*args: int) -> int:
                calls.append(args)
                return result

            return ctypes.CFUNCTYPE(WORD, *ARGS)(callback)

        callbacks = [
            record(-1), record(12), record(0x1234FFFFFFFF), record(0x123400000000),
            record(0x100000012), record(0x100000000), record(0x1234FFFFFFFF),
            record(999), ctypes.CFUNCTYPE(ctypes.c_void_p)(lambda: ctypes.addressof(errno)),
        ]
        for i, callback in enumerate(callbacks):
            ctypes.c_void_p.from_address(base + data + i * 8).value = ctypes.cast(
                callback, ctypes.c_void_p
            ).value
        libc = ctypes.CDLL(None)
        assert libc.mprotect(
            ctypes.c_void_p(base + text), ctypes.c_size_t(page), mmap.PROT_READ | mmap.PROT_EXEC
        ) == 0
        functions = [ctypes.CFUNCTYPE(WORD, *ARGS)(base + text + off) for off in offsets]
        read, write, open_file, close, seek, map_memory, unmap, remap = functions
        args = (9, 15, 21, 0, -1, 0)
        assert read(*args) == -4
        assert write(*args) == 12
        assert open_file(*args) == -4
        assert calls[-1][:3] == (9, 0x601, 21)
        assert open_file(9, 0, 21, 0, -1, 0) == -4
        assert calls[-1][:3] == (9, 0, 21)
        assert close(*args) == 0
        assert seek(*args) == 0x100000012
        assert map_memory(*args) == 0x100000000
        assert calls[-1] == (9, 15, 21, 0x1002, -1, 0)
        assert unmap(*args) == -4
        assert remap(*args) == -1
    print("PASS 8 core Intel POSIX adapters, Darwin flags and negative errno")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
