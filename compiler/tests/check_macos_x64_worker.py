"""Run the Intel worker adapter against real Linux processes via ABI shims."""

import ctypes as c
import errno
import os
from pathlib import Path
import stat
import sys
import tempfile

from check_macos_x64_source import run


def worker_imports(executable: Path) -> dict:
    """Translate Darwin's opaque spawn actions and flags to Linux libc."""
    libc = c.CDLL(None, use_errno=True)
    path = os.fsencode(executable) + b"\0"
    actions = {}
    environ = c.c_void_p.in_dll(libc, "environ")
    interrupted = False

    def executable_path(dest, size):
        assert size[0] >= len(path)
        c.memmove(dest, path, len(path))
        return 0

    def init(handle):
        actions[handle] = c.create_string_buffer(128)
        return libc.posix_spawn_file_actions_init(actions[handle])

    def addopen(handle, fd, log, flags, mode):
        assert fd == 1 and flags == 0xA01 and mode == 0o600
        return libc.posix_spawn_file_actions_addopen(
            actions[handle], fd, log, os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode
        )

    def dup(handle, src, dest):
        assert (src, dest) == (1, 2)
        return libc.posix_spawn_file_actions_adddup2(actions[handle], src, dest)

    def spawn(pid, binary, handle, attr, argv, envp):
        assert binary == path[:-1] and attr is None and envp == environ.value
        return libc.posix_spawn(pid, binary, actions[handle], None, argv, c.c_void_p(envp))

    def destroy(handle):
        return libc.posix_spawn_file_actions_destroy(actions.pop(handle))

    def wait(pid, status, flags):
        nonlocal interrupted
        assert pid > 0 and flags == 0
        if not interrupted:
            interrupted = True
            c.set_errno(errno.EINTR)
            return -1
        return libc.waitpid(pid, status, flags)

    pointer, integer, string, integer_pointer = c.c_void_p, c.c_int, c.c_char_p, c.POINTER(c.c_int)
    return {
        "__NSGetExecutablePath": c.CFUNCTYPE(integer, pointer, integer_pointer)(executable_path),
        "__NSGetEnviron": c.CFUNCTYPE(pointer)(lambda: c.addressof(environ)),
        "_posix_spawn_file_actions_init": c.CFUNCTYPE(integer, pointer)(init),
        "_posix_spawn_file_actions_addopen": c.CFUNCTYPE(integer, pointer, integer, string, integer, integer)(addopen),
        "_posix_spawn_file_actions_adddup2": c.CFUNCTYPE(integer, pointer, integer, integer)(dup),
        "_posix_spawn_file_actions_destroy": c.CFUNCTYPE(integer, pointer)(destroy),
        "_posix_spawn": c.CFUNCTYPE(integer, integer_pointer, string, pointer, pointer, c.POINTER(string), pointer)(spawn),
        "_waitpid": c.CFUNCTYPE(integer, integer, integer_pointer, integer)(wait),
    }


def main(image: Path, scratch: Path) -> None:
    """Exercise an actual child with Unicode arguments and private logging."""
    with tempfile.TemporaryDirectory(dir=scratch) as directory:
        root = Path(directory)
        executable, log = root / "test worker", root / "private log.txt"
        executable.write_text(
            "#!/usr/bin/env python3\n"
            "import os, signal, sys\n"
            "assert sys.argv[1] == '__build-worker'\n"
            "if sys.argv[2].endswith('.signal'):\n"
            "    os.kill(os.getpid(), signal.SIGTERM)\n"
            "print('stdout: ' + sys.argv[2], flush=True)\n"
            "print('stderr: ' + os.environ['TIGR_TEST_INHERIT'], file=sys.stderr, flush=True)\n"
            "sys.exit(37)\n",
            encoding="utf-8",
        )
        os.environ["TIGR_TEST_INHERIT"] = "inherited"
        executable.chmod(0o700)
        assert run(image, [str(root / "đầu vào.txt"), str(log)], worker_imports(executable)) == 0
        assert stat.S_IMODE(log.stat().st_mode) == 0o600


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
