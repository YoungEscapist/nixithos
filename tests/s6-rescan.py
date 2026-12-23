"""Supervise private, initially down services in a temporary scan directory."""

from contextlib import contextmanager
import os
from pathlib import Path
import signal
import subprocess
from tempfile import TemporaryDirectory
import time


bin_dir = Path(os.environ["S6_BINDIR"])


def call(name, *args, check=True):
    return subprocess.run([bin_dir / ("s6-" + name), *args], check=check, timeout=5)


def wait(condition, message, timeout=5):
    deadline = time.monotonic() + timeout
    while not condition():
        if time.monotonic() >= deadline:
            raise AssertionError(message)
        time.sleep(0.01)


def running(path):
    return call("svok", path, check=False).returncode == 0


def stamp(path):
    # The leading TAI64N status timestamp changes on each supervisor start.
    status = path / "supervise/status"
    return status.read_bytes()[:12] if status.exists() else b""


def ready(path, previous=b"", timeout=5):
    wait(
        lambda: stamp(path) not in (b"", previous) and running(path),
        f"no fresh supervisor in {path}",
        timeout,
    )


def service(directory):
    # The build sandbox disallows the setgid bit s6 would set on event/.
    (directory / "event").mkdir(parents=True)
    (directory / "down").touch()
    return directory


def link(target, path):
    temporary = path.with_name(".replacement")
    temporary.symlink_to(target)
    temporary.replace(path)


@contextmanager
def tree():
    with TemporaryDirectory() as work:
        root = Path(work)
        scan = root / "scan"
        scan.mkdir()
        old = service(root / "old")
        new = service(root / "new")
        link(old, scan / "service")
        log = root / "scanner.log"
        with log.open("wb") as err:
            scanner = subprocess.Popen(
                [bin_dir / "s6-svscan", scan], start_new_session=True, stderr=err
            )
        try:
            ready(old)
            yield scan, old, new
        finally:
            try:
                if scanner.poll() is None:
                    call("svscanctl", "-t", scan)
                    scanner.wait(timeout=5)
                else:
                    raise AssertionError("scanner exited early")
                assert scanner.returncode == 0
            finally:
                if scanner.poll() is None:
                    # Only the session created above, never the system tree.
                    os.killpg(scanner.pid, signal.SIGKILL)
                    scanner.wait()
                print(log.read_text(), end="")


def replace_directory():
    with tree() as (scan, old, new):
        # Like s6-rc-update, reuse a name before requesting a scan.
        link(new, scan / "service")
        call("svc", "-x", old)
        wait(lambda: not running(old), "old supervisor still alive")
        time.sleep(1.5)  # let the one-second restart deadline pass
        assert not (new / "supervise").exists()
        call("svscanctl", "-a", scan)
        ready(new)
        previous = stamp(new)
        call("svc", "-x", new)
        ready(new, previous)
        call("svscanctl", "-an", scan)
        assert running(new)


def replace_before_chdir():
    # Simulate the scanner's final stat succeeding just before a rename.
    with TemporaryDirectory() as work:
        name = Path(work) / "service"
        old = service(Path(work) / "old")
        new = service(Path(work) / "new")
        link(old, name)
        expected = name.stat()
        link(new, name)
        call("supervise", name, f"--devino={expected.st_dev}:{expected.st_ino}")
        assert not (new / "supervise").exists()


def pending_restart():
    # Another start before the retry is due must not clear its timer.
    for _ in range(3):
        with tree() as (scan, old, new):
            previous = stamp(old)
            call("svc", "-x", old)
            wait(lambda: not running(old), "old supervisor still alive")
            link(new, scan / "other")
            # Request reaping in the same control write as the scan.
            call("svscanctl", "-za", scan)
            ready(new)
            if running(old):
                continue  # overloaded builder missed the one-second window
            ready(old, previous)
            assert running(new)
            return
    raise AssertionError("never exercised overlapping starts")


def fail_scan(scan, directory):
    # ENOTDIR is a transient scan error. A missing log would be valid.
    log = scan.parent / "scanner.log"
    offset = log.stat().st_size
    (directory / "log").symlink_to("down/unavailable")
    call("svscanctl", "-a", scan)
    wait(lambda: b"other/log" in log.read_bytes()[offset:], "no scan error")


def failed_logger_lookup():
    with tree() as (scan, old, new):
        link(new, scan / "other")
        fail_scan(scan, new)
        (new / "log").unlink()
        # The scanner should retry on its own after four seconds.
        ready(new, timeout=9)
        assert running(old)

        # A second failure, now with a live producer, must keep it tracked.
        fail_scan(scan, new)
        (new / "log").unlink()
        (scan / "other").unlink()
        call("svscanctl", "-an", scan)
        wait(lambda: not running(new), "live supervisor was not pruned")
        assert running(old)


def shutdown_during_retry():
    with tree() as (scan, old, new):
        link(new, scan / "other")
        fail_scan(scan, new)
        assert running(old)
        # Leave the error in place. The normal cleanup must still succeed.


for case in (
    replace_directory,
    replace_before_chdir,
    pending_restart,
    failed_logger_lookup,
    shutdown_during_retry,
):
    case()
    print("PASS", case.__name__)
