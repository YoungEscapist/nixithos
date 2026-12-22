"""Diskless PID 1 smoke test. Inputs are absolute paths to local build outputs."""
import os
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import tempfile

repo = Path(__file__).resolve().parents[1]
env = os.environ
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp, "root")
    plan = root / "run/units/.db/ninit"
    plan.mkdir(parents=True)
    for d in ("bin", "proc", "dev", "sys"):
        (root / d).mkdir()
    shutil.copy(env["BUSYBOX"], root / "bin/busybox")
    (root / "bin/sh").symlink_to("busybox")
    shutil.copy(env["NINIT"], root / "bin/ninit")
    for path in re.findall(r"/[^\s]+", sp.check_output(["ldd", env["NINIT"]], text=True)):
        dst = root / path[1:]
        dst.parent.mkdir(exist_ok=True, parents=True)
        shutil.copy(path, dst)

    def script(name, text):
        (root / name).write_text("#!/bin/sh\nset -eu\n" + text)
        (root / name).chmod(0o755)
    script("init", """
export PATH=/bin
busybox mount -t devtmpfs devtmpfs /dev
busybox mount -t proc proc /proc
busybox mount -t sysfs sysfs /sys
exec /bin/ninit /final
""")
    script("logger", """
busybox mkdir /run/log-lock
busybox cat >/dev/null
busybox sleep 0.1
busybox rmdir /run/log-lock
""")
    script("ready", """
echo ready > /run/ready
echo >&3
exec busybox sleep 30
""")
    script("boot", """
test "$(busybox cat /proc/1/comm)" = ninit
test -e /run/ready
test -e /run/parallel
ninit status bad | busybox grep -q 'State: stopped'
ninit status dependency | busybox grep -q 'State: stopped'
test ! -e /run/wrong
ninit status worker | busybox grep -q 'State: started'
ninit restart worker
ninit stop worker
test ! -e /run/log-lock
ninit start worker
ninit rescan
ninit list | busybox grep worker
echo NINIT-BOOT-OK
ninit poweroff
""")
    script("final", """
test "$1" = 1
test -e /run/stopped
echo NINIT-FINAL-OK
""")
    records = ["ninit-1"]
    def add(name, rank, kind, deps, argv, down=(), notify=False, logger=()):
        fields = [name, str(rank), kind, str(int(notify)), "/", "", "5000", deps, "2000",
                  str(len(argv)), str(len(down)), *argv, *down, *logger]
        records.append("\0".join(fields))
    add("worker", 1, "process", "", ["/ready"], notify=True, logger=["/logger"])
    add("parallel", 1, "scripted", "", ["/bin/busybox", "touch", "/run/parallel"],
        ["/bin/busybox", "touch", "/run/stopped"])
    add("bad", 1, "scripted", "", ["/bin/busybox", "false"])
    add("dependency", 2, "scripted", "+bad", ["/bin/busybox", "touch", "/run/wrong"])
    add("boot", 3, "scripted", "?dependency ?worker +parallel", ["/boot"])
    (plan / "plan").write_text("\n".join(records) + "\n")
    sp.run([sys.executable, repo / "pkgs/ninit/verify.py", env["ENGINE"], plan / "plan"], check=True)
    check = [env["NINIT"], "--check", plan]
    sp.run(check, check=True)
    data = (plan / "plan").read_bytes()
    for broken in (data.replace(b"+bad", b"+absent"), data.replace(b"+bad", b"+boot"),
                   data.replace(b"dependency\x002", b"dependency\x001"),
                   data + records[1].encode() + b"\n"):
        (plan / "plan").write_bytes(broken)
        assert sp.run(check, capture_output=True).returncode == 1
    (plan / "plan").write_bytes(data)
    dispatch = plan / "dispatch"
    table = dispatch.read_bytes()
    dispatch.write_bytes(b"11111111")
    assert sp.run(check, capture_output=True).returncode == 1
    dispatch.write_bytes(table)
    initrd = Path(tmp, "initrd")
    with initrd.open("wb") as target:
        sp.run(["cpio", "-o", "-H", "newc", "--owner=0:0"], cwd=root, stdout=target, check=True,
               input="".join(str(p.relative_to(root))+"\n" for p in root.rglob("*")).encode())
    accel = "kvm" if os.access("/dev/kvm", os.R_OK | os.W_OK) else "tcg"
    out = sp.run([env["QEMU"], "-accel", accel, "-m", "512", "-smp", "2", "-nodefaults",
                  "-no-reboot", "-display", "none", "-serial", "stdio", "-nic", "none",
                  "-kernel", env["KERNEL"], "-initrd", initrd,
                  "-append", "console=ttyS0 quiet panic=1 rdinit=/init"],
                 stdin=sp.DEVNULL, stdout=sp.PIPE, stderr=sp.STDOUT, timeout=45, text=True)
    print(out.stdout)
    assert out.returncode == 0 and "NINIT-BOOT-OK" in out.stdout and "NINIT-FINAL-OK" in out.stdout
    assert "Kernel panic" not in out.stdout
