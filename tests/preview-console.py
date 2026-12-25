"""Check the real serial login, selected init, guest storage and clean exit."""
import os
import pty
import select
import signal
import sys
import time

pid, fd = pty.fork()
if pid == 0:
    os.execl(sys.argv[1], sys.argv[1], "2048", "2")

deadline = time.monotonic() + 180
log = bytearray()


def expect(marker):
    start = len(log)
    while marker not in log[start:]:
        if not select.select([fd], [], [], max(0, deadline - time.monotonic()))[0]:
            raise TimeoutError(marker)
        data = os.read(fd, 16384)
        if not data:
            raise EOFError(marker)
        log.extend(data)


try:
    expect(b"alice@preview-test")
    # Keep the success marker out of the input echoed by the terminal.
    os.write(fd, (
        b'test "$(id -un)" = alice && test "$(cat /proc/1/comm)" = dinit && '
        b'test "$(candidate-only)" = candidate && '
        b'test "$(ls /sys/class/net)" = lo && test "$(ls /sys/block)" = vda && '
        b'test "$(cat /sys/block/vda/ro)" = 1 && '
        b'test ! -e /host && test ! -e /run/current-system/nixith/source.json && '
        b'! grep -q invalid-host-parameter /proc/cmdline && '
        b'printf "PREVIEW_%s\\n" OK\n'
    ))
    expect(b"PREVIEW_OK")
    os.write(fd, b"\x01x")  # QEMU's Ctrl+A X
    while time.monotonic() < deadline:
        done, status = os.waitpid(pid, os.WNOHANG)
        if done:
            pid = None
            assert os.waitstatus_to_exitcode(status) == 0, status
            break
        time.sleep(0.1)
    else:
        raise TimeoutError("preview did not exit")
except BaseException:
    print(log[-4000:].decode(errors="replace"), file=sys.stderr)
    raise
finally:
    if pid is not None:
        os.killpg(pid, signal.SIGTERM)
        os.waitpid(pid, 0)
    os.close(fd)
