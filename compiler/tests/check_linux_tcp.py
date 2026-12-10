"""Exercise a native Linux TCP fixture against an independent loopback peer."""
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time

def check_bulk(client):
    """Verify the concatenated byte ranges from the native fixture."""
    lengths = [*range(1, 18), 31, 32, 33, 4093, 4094, 4095, 4096]
    data = bytes((211 * i + 19) & 255 for i in range(4104))
    expected = b"".join(data[length % 7 + 1: length % 7 + 1 + length] for length in lengths)
    received = bytearray()
    while chunk := client.recv(4096):
        received.extend(chunk)
    if received != expected:
        raise ValueError("socket bulk write changed bytes or ordering")


def peer(listener, mode, errors):
    try:
        client, _ = listener.accept()
        with client:
            if mode == "timeout":
                time.sleep(0.25)
            elif mode == "bulk":
                client.settimeout(2)
                check_bulk(client)
            else:
                client.settimeout(1)
                request = bytearray()
                while len(request) < 4:
                    chunk = client.recv(4 - len(request))
                    if not chunk:
                        raise EOFError("client closed before the complete request")
                    request.extend(chunk)
                if request != b"\0\x01\x80\xff":
                    raise ValueError(f"write altered the requested byte range: {request!r}")
                client.sendall(b"\0\x01")
                time.sleep(0.02)
                client.sendall(b"\x80\xff")
                client.shutdown(socket.SHUT_WR)
    except (OSError, EOFError, ValueError) as error:
        errors.append(error)

def run(binary, mode):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        errors = []
        if mode != "refused":
            listener.listen(1)
            listener.settimeout(4)
            server = threading.Thread(target=peer, args=(listener, mode, errors))
            server.start()
        # Linux native sys.argv excludes the executable name.
        result = subprocess.run([binary, "tcp-check", str(port), mode], capture_output=True,
                                text=True, timeout=6, check=False)
        if mode != "refused":
            server.join()
    if errors or result.returncode != 0 or result.stdout.strip() != f"PASS {mode}":
        raise RuntimeError((mode, result.returncode, result.stdout, result.stderr, errors))
    print(f"{mode}: exit 0")

if __name__ == "__main__":
    binary = Path(sys.argv[1]).resolve()
    for mode in ("refused", "timeout", "data", "bulk"):
        run(binary, mode)
