"""Exercise the Linux wait helpers without a live VT, unit manager or daemon."""
import os
from pathlib import Path
import signal
import socket
import subprocess as sp
import sys
import tempfile
import time


def run(cmd, **kwargs):
    return sp.run(cmd, check=True, timeout=9, **kwargs)


def until_waiting(proc, event):
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        assert proc.poll() is None, (event, proc.returncode)
        status = Path(f"/proc/{proc.pid}/status").read_text()
        if "State:\tS" in status:
            return
        time.sleep(0.005)
    raise AssertionError(event)


def resumed(proc):
    out, _ = proc.communicate(timeout=3)
    assert proc.returncode == 0 and int(out) == proc.pid, (proc.returncode, out)


def idle(vt, directory):
    flag = directory / "booting"
    wait = [vt, "--idle", flag]
    run(wait)
    command = [*wait, "no-vt", "--exec", "", sys.executable, "-c",
               "import os; print(os.getpid())"]
    for action in ("delete", "rename", "signal"):
        flag.touch()
        with sp.Popen(command, stdout=sp.PIPE) as proc:
            until_waiting(proc, action)
            if action == "signal":
                proc.terminate()
                assert proc.wait(timeout=2) == -signal.SIGTERM
            else:
                if action == "rename":
                    flag.rename(directory / "moved")
                else:
                    flag.unlink()
                resumed(proc)
    start = time.monotonic()
    run(wait)
    assert 4.98 < time.monotonic() - start < 8
    for _ in range(25):
        flag.touch()
        with sp.Popen(wait) as proc:
            flag.unlink()
            assert proc.wait(timeout=2) == 0


def listeners(wait, index, mode):
    pairs = [socket.socketpair() for _ in range(2)]
    try:
        # Keep the sending ends in this process only. The child receives
        # exactly the two expected descriptors, just as from LISTEN_FDS.
        setup = """
import os, sys
import fcntl
first, second = [fcntl.fcntl(int(v), fcntl.F_DUPFD_CLOEXEC, 5) for v in sys.argv[1:3]]
for v in sys.argv[1:3]: os.close(int(v))
os.dup2(first, 3, inheritable=True)
os.dup2(second, 4, inheritable=True)
if sys.argv[3] == 'invalid':
    os.close(4)
os.execv(sys.argv[4], sys.argv[4:])
"""
        fds = tuple(sock.fileno() for sock, _ in pairs)
        cmd = [sys.executable, "-c", setup, *map(str, fds), mode, wait, "-n", "2"]
        if mode == "ready":
            cmd.extend(["--", sys.executable, "-c",
                        "import os; assert all(not os.path.exists(f'/proc/self/fd/{i}') "
                        "for i in [3, 4]); print(os.getpid())"])
        with sp.Popen(cmd, pass_fds=fds, stdout=sp.PIPE) as proc:
            if mode == "invalid":
                assert proc.wait(timeout=2) == 111
                return
            until_waiting(proc, mode)
            if mode == "signal":
                proc.terminate()
                assert proc.wait(timeout=2) == -signal.SIGTERM
                return
            pairs[index][1].sendall(b"unread")
            if mode == "ready":
                resumed(proc)
            else:
                assert proc.wait(timeout=3) == 0
            pairs[index][0].settimeout(2)
            assert pairs[index][0].recv(16) == b"unread"
    finally:
        for a, b in pairs:
            a.close()
            b.close()


def active(wait, directory):
    status = directory / "supervisor"
    cmd = [wait, "-s", status, "--", sys.executable, "-c", "import os; print(os.getpid())"]
    for line in (None, "invalid", "0 0 -1 u 1234 finish", "1 1 1 u 1234 run"):
        if line:
            status.write_text(line)
        with sp.Popen(cmd, stdout=sp.PIPE) as proc:
            resumed(proc)
    for terminate in (False, True):
        with sp.Popen([sys.executable, "-c", "import time; time.sleep(6)"]) as child:
            try:
                status.write_text(f"1 1 {child.pid} u {os.getpid()} run\n")
                with sp.Popen(cmd, stdout=sp.PIPE) as proc:
                    until_waiting(proc, "active")
                    if terminate:
                        proc.terminate()
                        assert proc.wait(timeout=2) == -signal.SIGTERM
                        assert child.poll() is None
                    else:
                        child.terminate()
                        child.wait(timeout=2)
                        resumed(proc)
            finally:
                if child.poll() is None:
                    child.terminate()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        directory = Path(work)
        tools = Path(__file__).resolve().parents[1] / "pkgs/unit-tools"
        for name in ("unit-vt-wait", "unit-socket-wait"):
            run([os.getenv("CC", "cc"), "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                 "-O2", tools / f"{name}.c", "-o", directory / name])
        idle(directory / "unit-vt-wait", directory)
        waiter = directory / "unit-socket-wait"
        for index in (0, 1):
            for mode in ("ready", "legacy"):
                listeners(waiter, index, mode)
        for mode in ("invalid", "signal"):
            listeners(waiter, 0, mode)
        active(waiter, directory)
    print("Runtime wait helpers passed")
