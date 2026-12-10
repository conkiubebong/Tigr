"""Verify the native file-handle fixture against the host filesystem."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main(binary: Path) -> None:
    """Run each fixture invocation in a fresh directory on the build drive."""
    with tempfile.TemporaryDirectory(dir=binary.parent) as tmp:
        directory = Path(tmp)
        long_directory = directory / ("d" * 110) / ("e" * 110)
        long_directory.mkdir(parents=True)
        assert len(str(long_directory).encode()) > 255
        for parent in (directory, long_directory):
            path = parent / "dữ-liệu.bin"
            result = subprocess.run([str(binary), str(path), str(parent)], timeout=5)
            assert result.returncode == 0, f"File metadata fixture exited {result.returncode}"
            assert path.read_bytes() == bytes(8191) + b"X"
            result = subprocess.run([str(binary), "unlink", str(path)], timeout=5)
            assert result.returncode == 0 and not path.exists()
            staged = parent / "tệp tạm"
            path.write_bytes(b"existing content")
            subprocess.run([str(binary), "publish", str(staged), str(path), "-17"], timeout=5, check=True)
            assert path.read_bytes() == b"existing content"
            assert staged.read_bytes() == b"M"
            staged.unlink()
            path.unlink()
            subprocess.run([str(binary), "publish", str(staged), str(path), "0"], timeout=5, check=True)
            assert path.read_bytes() == b"M"
            assert not staged.exists()
    with tempfile.TemporaryDirectory() as tmp:
        created = Path(tmp) / "thư mục riêng"
        subprocess.run([str(binary), "mkdir", str(created)], timeout=5, check=True)
        assert created.is_dir() and created.stat().st_mode & 0o777 == 0o700
        fifo = Path(tmp) / "pending-writer"
        os.mkfifo(fifo)
        subprocess.run([str(binary), "fifo", str(fifo)], timeout=5, check=True)
        staged, published = Path(tmp) / "staged", Path(tmp) / "published"
        subprocess.run([str(binary), "publish", str(staged), str(published), "0"], timeout=5, check=True)
        assert published.read_bytes() == b"M" and not staged.exists()
    print("Linux metadata verified: paths, locks, FIFO, exclusive creation and no-clobber publish")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
