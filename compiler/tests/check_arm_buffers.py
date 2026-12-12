"""Shared run-time assertions for the ARM scalar buffer probe."""

import subprocess


def check_buffers(command: list) -> None:
    """Run success, overlapping copies, and bounds and allocation failures."""
    valid = subprocess.run([*command, "check"], capture_output=True, check=True)
    assert valid.stdout == b"buffer check passed\n" and not valid.stderr, valid
    copy_error = b"trap: list.copy_from: offsets and count are out of range for a list\n"
    failures = {
        "negative-new": b"trap: bytearray: negative length\n",
        "negative-resize": b"trap: list.resize: negative length\n",
        "large-resize": b"trap: allocation or ownership failure\n",
        "negative-offset": copy_error,
        "negative-count": copy_error,
        "wide-source-offset": copy_error,
        "wide-target-offset": copy_error,
        "wide-count": copy_error,
        "short-target": copy_error,
        "past-end": copy_error,
    }
    for mode, stderr in failures.items():
        result = subprocess.run([*command, mode], capture_output=True, check=False)
        assert result.returncode == 70 and result.stderr == stderr and not result.stdout, (mode, result)
