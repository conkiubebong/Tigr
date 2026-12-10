"""Drive the Linux readiness fixture with two independent loopback sockets."""

from contextlib import closing
from pathlib import Path
import socket
import subprocess
import sys


def listener():
    """Open a one-client localhost socket with bounded acceptance."""
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.bind(("127.0.0.1", 0))
    server.listen(1)
    server.settimeout(4)
    return server


def run(binary):
    """Make each transition observable before the next one can happen."""
    with closing(listener()) as left, closing(listener()) as right:
        command = [binary, "poll-fixture", str(left.getsockname()[1]), str(right.getsockname()[1])]
        with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as child:
            try:
                with closing(left.accept()[0]) as video, closing(right.accept()[0]) as window:
                    video.settimeout(4)
                    if video.recv(1) != b"\x01":
                        raise RuntimeError("first readiness handshake failed")
                    window.sendall(b"\xb0")
                    if video.recv(1) != b"\x02":
                        raise RuntimeError("second readiness handshake failed")
                    window.sendall(b"\xb1")
                    video.sendall(b"\xa1")
                    video.shutdown(socket.SHUT_WR)
                    output, errors = child.communicate(timeout=4)
                if child.returncode or not output.startswith("PASS ") or errors:
                    raise RuntimeError(f"exit {child.returncode}: {output}{errors}")
                print(output.strip())
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait(timeout=4)


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve())
