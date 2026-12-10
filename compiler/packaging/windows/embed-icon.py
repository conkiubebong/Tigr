"""Attach the project icon to a Windows release copy."""

import argparse
import ctypes as c
from ctypes import wintypes as w
from pathlib import Path
import struct


def embed(executable: Path, icon: Path) -> None:
    """Write individual RT_ICON images and their RT_GROUP_ICON directory."""
    blob = icon.read_bytes()
    reserved, kind, count = struct.unpack_from("<HHH", blob)
    if (reserved, kind) != (0, 1) or not count or 6 + count * 16 > len(blob):
        raise ValueError("invalid ICO header")
    images = []
    group = bytearray(blob[:6])
    for index in range(count):
        offset = 6 + index * 16
        size, start = struct.unpack_from("<II", blob, offset + 8)
        if start < 6 + count * 16 or size == 0 or start + size > len(blob):
            raise ValueError("invalid ICO image range")
        identifier = 101 + index
        images.append((3, identifier, blob[start:start + size]))
        group += blob[offset:offset + 12] + struct.pack("<H", identifier)
    images.append((14, 1, bytes(group)))

    kernel = c.WinDLL("kernel32", use_last_error=True)
    kernel.BeginUpdateResourceW.argtypes = (w.LPCWSTR, w.BOOL)
    kernel.BeginUpdateResourceW.restype = w.HANDLE
    kernel.UpdateResourceW.argtypes = (
        w.HANDLE, c.c_void_p, c.c_void_p, w.WORD, c.c_void_p, w.DWORD,
    )
    kernel.UpdateResourceW.restype = w.BOOL
    kernel.EndUpdateResourceW.argtypes = (w.HANDLE, w.BOOL)
    kernel.EndUpdateResourceW.restype = w.BOOL
    handle = kernel.BeginUpdateResourceW(str(executable.resolve(strict=True)), False)
    if not handle:
        raise c.WinError(c.get_last_error())
    try:
        for resource_type, identifier, contents in images:
            data = c.create_string_buffer(contents)
            if not kernel.UpdateResourceW(handle, resource_type, identifier, 0, data, len(contents)):
                raise c.WinError(c.get_last_error())
    except BaseException:
        kernel.EndUpdateResourceW(handle, True)
        raise
    if not kernel.EndUpdateResourceW(handle, False):
        raise c.WinError(c.get_last_error())


def main() -> None:
    """Read the executable and icon paths."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("icon", type=Path)
    args = parser.parse_args()
    embed(args.executable, args.icon)


if __name__ == "__main__":
    main()
