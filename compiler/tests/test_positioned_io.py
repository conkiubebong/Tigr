"""Check the ELF's data and the shared descriptor position against Linux I/O."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


binary = Path(sys.argv[1]).resolve()
with tempfile.TemporaryFile() as test_file:
    fd = test_file.fileno()
    assert os.write(fd, b"ABCD") == 4
    os.utime(fd, (1700000123, 1700000123))
    os.lseek(fd, 3, os.SEEK_SET)
    result = subprocess.run([str(binary), str(fd)], pass_fds=(fd,), timeout=5)
    assert result.returncode == 0, f"Tigr self-check exited {result.returncode}"
    assert os.lseek(fd, 0, os.SEEK_CUR) == 3
    expected = b"ADZD" + bytes(13) + bytes(i % 251 for i in range(1, 4097))
    assert os.pread(fd, len(expected) + 1, 0) == expected + b"\0"
    assert os.fstat(fd).st_size == (1 << 32) + 31

directory = os.open(binary.parent, os.O_RDONLY | os.O_DIRECTORY)
try:
    subprocess.run([str(binary), "nonregular", str(directory)], pass_fds=(directory,), timeout=5, check=True)
finally:
    os.close(directory)
reader, writer = os.pipe()
try:
    subprocess.run([str(binary), "nonregular", str(reader)], pass_fds=(reader,), timeout=5, check=True)
finally:
    os.close(reader)
    os.close(writer)
print("Linux positioned I/O verified: 4113 bytes, offset 3, 64-bit size, mtime, directory and pipe rejection")
