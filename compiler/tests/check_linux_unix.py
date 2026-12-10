"""Check native Unix pathname sockets with an independent peer."""
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading

def serve(listener, errors):
    try:
        connection, _ = listener.accept()
        with connection:
            connection.settimeout(3)
            if connection.recv(1) != b"\xab":
                raise ValueError("socket peer received the wrong byte")
            connection.sendall(b"\xcd")
    except (OSError, ValueError) as error:
        errors.append(error)

def run(binary):
    with tempfile.TemporaryDirectory(prefix="tigr-unix-") as folder:
        path = str(Path(folder) / "local.sock")
        absent = subprocess.run([binary, "unix-check", path, "missing"],
                                capture_output=True, text=True, timeout=5, check=False)
        if absent.returncode != 0 or absent.stdout.strip() != "PASS missing":
            raise RuntimeError((absent.returncode, absent.stdout, absent.stderr))
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
            listener.bind(path)
            listener.listen(1)
            listener.settimeout(3)
            errors = []
            worker = threading.Thread(target=serve, args=(listener, errors))
            worker.start()
            child = subprocess.run([binary, "unix-check", path, "unix"],
                                   capture_output=True, text=True, timeout=5, check=False)
            worker.join()
        if errors or child.returncode != 0 or child.stdout.strip() != "PASS unix":
            raise RuntimeError((child.returncode, child.stdout, child.stderr, errors))
        print("PASS Unix pathname, refused invalid paths, read/write, close, list reuse")

if __name__ == "__main__":
    run(str(Path(sys.argv[1]).resolve()))
