"""Boot a DaoMai EFI probe with QEMU and verify that firmware shuts down."""
from argparse import ArgumentParser
from pathlib import Path
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory


def verify_pe(path: Path) -> None:
    """Verify the EFI subsystem, entry point and absence of imported DLLs."""
    data = path.read_bytes()
    if data[:2] != b"MZ":
        raise ValueError("missing MZ header")
    pe, = struct.unpack_from("<I", data, 0x3C)
    if data[pe:pe + 4] != b"PE\0\0" or struct.unpack_from("<H", data, pe + 4)[0] != 0x8664:
        raise ValueError("expected x64 PE")
    optional = pe + 24
    magic, = struct.unpack_from("<H", data, optional)
    entry, = struct.unpack_from("<I", data, optional + 16)
    subsystem, = struct.unpack_from("<H", data, optional + 68)
    imports = struct.unpack_from("<II", data, optional + 120)
    if magic != 0x20B or subsystem != 10 or entry == 0 or imports != (0, 0):
        raise ValueError("expected an import-free x64 EFI application")


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--code", default="/usr/share/OVMF/OVMF_CODE_4M.fd", type=Path)
    parser.add_argument("--vars", default="/usr/share/OVMF/OVMF_VARS_4M.fd", type=Path)
    parser.add_argument("--qemu", default="qemu-system-x86_64")
    args = parser.parse_args()
    verify_pe(args.image)
    with TemporaryDirectory(prefix="tigr-uefi-") as temp:
        root = Path(temp)
        esp = root / "esp"
        boot = esp / "EFI" / "BOOT"
        boot.mkdir(parents=True)
        shutil.copy2(args.image, boot / "BOOTX64.EFI")
        variables = root / "vars.fd"
        shutil.copy2(args.vars, variables)
        command = [args.qemu, "-machine", "q35", "-accel", "tcg", "-m", "128",
                   "-drive", f"if=pflash,format=raw,readonly=on,file={args.code.resolve()}",
                   "-drive", f"if=pflash,format=raw,file={variables}",
                   "-drive", f"format=raw,file=fat:rw:{esp}",
                   "-display", "none", "-serial", "stdio", "-monitor", "none", "-nic", "none"]
        try:
            result = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=45)
        except subprocess.TimeoutExpired as error:
            for stream in (error.stdout, error.stderr):
                if stream:
                    print(stream.decode(errors="replace"), end="")
            raise RuntimeError("UEFI probe did not shut down") from error
        print(result.stdout, end="")
        if result.returncode != 0 or "starting Boot" not in result.stdout:
            raise RuntimeError(f"UEFI probe failed ({result.returncode}): {result.stderr}")
    print("UEFI probe booted, checked scalar arithmetic, and shut down")


if __name__ == "__main__":
    main()
