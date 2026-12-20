"""Compatibility entry point for release jobs still using the old filename.

The PowerShell and POSIX launchers can also be invoked directly. All checks
run in lib_fault_probe_host.tg.
"""

import subprocess
import sys
from pathlib import Path


if __name__ == "__main__":
    if sys.platform == "win32":
        launcher = ["pwsh", "-NoProfile", "-File", str(Path(__file__).with_suffix(".ps1"))]
    else:
        launcher = ["sh", str(Path(__file__).with_suffix(".sh"))]
    raise SystemExit(subprocess.call(launcher + sys.argv[1:]))
