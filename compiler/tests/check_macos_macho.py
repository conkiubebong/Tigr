"""Inspect the images emitted by macos_macho_probe.tg on any host."""

import argparse
import hashlib
import struct
from pathlib import Path


def check_signature(blob: bytes, signature_offset: int, signature_size: int, text_size: int) -> None:
    """Validate the CodeDirectory and recompute all page hashes independently."""
    assert signature_offset % 16 == signature_size % 16 == 0
    assert signature_offset + signature_size == len(blob)
    signature = blob[signature_offset:]
    assert struct.unpack_from(">5I", signature) == (0xFADE0CC0, signature_size, 1, 0, 20)
    directory = signature[20:]
    magic, size, version, flags, hash_offset, ident_offset, special, slots, limit = struct.unpack_from(
        ">9I", directory
    )
    assert (magic, size, version, flags) == (0xFADE0C02, len(directory), 0x20400, 0x20002)
    assert special == 0 and limit == signature_offset
    assert directory[36:40] == bytes([32, 2, 0, 12])
    assert struct.unpack_from(">4I", directory, 40) == (0, 0, 0, 0)
    assert struct.unpack_from(">4Q", directory, 56) == (0, 0, text_size, 1)
    assert ident_offset == 88
    assert directory[ident_offset:hash_offset] == b"tigr.executable\0"
    for index, start in enumerate(range(0, limit, 4096)):
        digest = hashlib.sha256(blob[start : min(limit, start + 4096)]).digest()
        offset = hash_offset + index * 32
        assert directory[offset : offset + 32] == digest
    assert slots == (limit + 4095) // 4096
    assert not any(directory[hash_offset + slots * 32 :])


def check_image(path: Path, cpu: int, page: int, expected_code: bytes) -> None:
    """Verify mappings, entry, library bindings and writable initialized data."""
    blob = path.read_bytes()
    magic, arch, subtype, kind, count, commands_size, flags, reserved = struct.unpack_from(
        "<8I", blob
    )
    assert (magic, arch, kind, flags, reserved) == (0xFEEDFACF, cpu, 2, 0x200084, 0)
    assert subtype == (3 if cpu == 0x01000007 else 0)
    cursor = 32
    segments = []
    commands = {}
    for _ in range(count):
        op, size = struct.unpack_from("<2I", blob, cursor)
        assert size >= 8 and size % 8 == 0 and cursor + size <= 32 + commands_size
        command = blob[cursor : cursor + size]
        if op == 0x19:
            name, address, span, offset, filesz, maxprot, prot, sections, _ = struct.unpack_from(
                "<16s4Q4I", command, 8
            )
            assert size == 72 + sections * 80
            assert offset % page == address % page == span % page == 0
            assert filesz <= span and offset + filesz <= len(blob)
            assert maxprot == prot and (prot & 6) != 6
            segments.append((name.rstrip(b"\0"), address, offset, filesz, prot))
            if sections:
                section, parent, addr, length, start, align = struct.unpack_from(
                    "<16s16s2Q2I", command, 72
                )
                assert parent == name and start % (1 << align) == 0
                assert addr - address == start - offset
                assert offset <= start <= start + length <= offset + filesz
                assert section.rstrip(b"\0") in {b"__text", b"__data"}
        else:
            assert op not in commands
            commands[op] = command
        cursor += size
    assert cursor == 32 + commands_size and cursor <= page
    assert [segment[0] for segment in segments] == [b"__PAGEZERO", b"__TEXT", b"__DATA", b"__LINKEDIT"]
    assert [segment[4] for segment in segments] == [0, 5, 3, 1]
    entry, stack = struct.unpack_from("<2Q", commands[0x80000028], 8)
    assert entry == page and stack == 0
    assert blob[entry : entry + len(expected_code)] == expected_code
    assert commands[14][12:].rstrip(b"\0") == b"/usr/lib/dyld"
    assert commands[12][24:].rstrip(b"\0") == b"/usr/lib/libSystem.B.dylib"
    data_start = segments[2][2]
    if cpu == 0x01000007:
        assert blob[data_start : data_start + 32] == bytes(32)
    else:
        assert blob[data_start : data_start + 18] == bytes(16) + b"\x13\x11"
    link_start = segments[3][2]
    assert link_start == 3 * page
    bind, bind_size = struct.unpack_from("<2I", commands[0x80000022], 16)
    assert bind == link_start
    assert blob[bind : bind + bind_size] == b"\x11\x51\x72\0\x40_write\0\x90\x72\x08\x40_exit\0\x90\0"
    symoff, nsyms, stroff, strsize = struct.unpack_from("<4I", commands[2], 8)
    assert bind + bind_size <= symoff and symoff % 8 == 0
    assert nsyms == 2 and symoff + nsyms * 16 == stroff
    signature_offset, signature_size = struct.unpack_from("<2I", commands[29], 8)
    assert 0 <= signature_offset - (stroff + strsize) < 16
    assert not any(blob[stroff + strsize : signature_offset])
    assert link_start + segments[3][3] == len(blob)
    check_signature(blob, signature_offset, signature_size, segments[1][3])
    assert struct.unpack_from("<6I", commands[11], 8) == (0, 0, 0, 0, 0, 2)
    for index, name in enumerate((b"_write\0", b"_exit\0")):
        name_index, typ, section, desc, val = struct.unpack_from("<IBBHQ", blob, symoff + 16 * index)
        assert (typ, section, desc, val) == (1, 0, 0x100, 0)
        assert blob[stroff + name_index : stroff + name_index + len(name)] == name


def main() -> None:
    """Check the Intel and Apple Silicon probe files supplied by the caller."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("intel", type=Path)
    parser.add_argument("arm64", type=Path)
    args = parser.parse_args()
    intel_entry = bytes.fromhex(
        "4089f8 48890506100000 48893507100000 4883ec28 e80c000000"
        " 4883c428 48c7c000000000 c3 488b0de30f0000 e900000000"
        " 4089cf 4883ec08 ff15c90f0000 cc"
    )
    check_image(args.intel, 0x01000007, 4096, intel_entry)
    check_image(args.arm64, 0x0100000C, 16384, bytes.fromhex("40058052c0035fd6"))
    print("PASS Mach-O x86_64 and arm64 headers, imports and ad-hoc SHA-256 signatures")


if __name__ == "__main__":
    main()
