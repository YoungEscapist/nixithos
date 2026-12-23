"""Differential checks for systemctl under ninit, without a running PID 1."""
import itertools
import os
from pathlib import Path
import socket
import subprocess
import threading

db = Path("db")
root = Path("state")
for subdir in ("db/ninit", "db/units", "state/.sv", "timers"):
    Path(subdir).mkdir(parents=True)
(root / ".db").symlink_to(db.resolve())

records = Path("records")
records.write_text("[{+}     ] multi-user.target\n[{+}     ] dev∖x2dextra.device\n[     {-}] down.target\n")
listener = socket.socket(socket.AF_UNIX)
listener.bind(os.path.abspath("control"))
listener.listen()


def manager():
    while True:
        with listener.accept()[0] as conn:
            assert conn.makefile("rb").readline() == b"list 0 0 0 \n"
            conn.sendall(records.read_bytes() + b"+OK\n")


threading.Thread(target=manager, daemon=True).start()
rows = []
supervisor = os.getpid()


def add(name, typ, state="", result="", status=None, desc="Тест %i", boot=1):
    kind = name.rsplit(".", 1)[1]
    atom = name.removesuffix(".service")
    rows.append((name, kind, typ, str(boot), atom, desc))
    unit = root / name
    unit.mkdir()
    if state:
        (unit / "state").write_text(state + "\n")
    if result:
        (unit / "result").write_text(result + "\n")
    if status:
        up, ready, phase = status
        (root / ".sv" / atom).write_text(f"{up} {ready} 2 u {supervisor} {phase}\n")
    if desc:
        (db / "units" / name).write_text(f"[Unit]\nDescription={desc}\n")


up = (1, 1, "run")
starting = (1, 0, "run")
exited = (0, 0, "exit")
add("multi-user.target", "target")
add("down.target", "target", boot=0)
add(r"dev\x2dextra.device", "device", desc="")
add("foo.socket", "socket", "active", "listening")
add("path.path", "path", status=starting)
add("start.automount", "automount", status=starting)
add("ready.automount", "automount", status=up)
add("job.timer", "timer", status=up)
add("ready.service", "notify", "active", status=up, desc="  A = \\ *  ")
add("disabled.service", "simple", "inactive", boot=0)
add("exit.service", "simple", "active", "exited", exited)
add("stale.service", "simple", "active", status=exited)
add("template@1.service", "simple", "active", status=up, desc="")
add("Long" * 20 + ".mount", "mount", "active", "mounted")
for i, (state, result, status, typ) in enumerate(itertools.product(
    ("active", "inactive", "activating", "failed", ""),
    ("", "exited", "auto-restart", "exit-code"),
    (None, up, starting, exited, (0, 0, "idle")),
    ("simple", "oneshot"),
)):
    add(f"test{i}.service", typ, state, result, status, boot=i % 2)

listing = db / "listing.tsv"
index = db / "index.tsv"
table = "".join("\t".join(row) + "\n" for row in sorted(rows))
table += "alias.service\talias\tready.service\t\t\t\n"
listing.write_text(table)
index.write_text("".join(
    "\t".join((n, k, t, "1", b, a, a, a)) + "\n" for n, k, t, b, a, _ in sorted(rows)
) + "alias.service\talias\tready.service\t0\t0\tready\t\t\n")


def run(exe, words, **env):
    p = subprocess.run([exe, *words.split()], env={**os.environ, **env}, capture_output=True, timeout=15)
    return p.returncode, p.stdout, p.stderr


def compare(words, **env):
    expect = run("./reference", words, **env)
    actual = run("./native", words, **env)
    assert expect[0] == 0 and not expect[2], (words, expect[0], expect[2])
    if actual != expect:
        for i, pair in enumerate(itertools.zip_longest(expect[1].splitlines(), actual[1].splitlines())):
            assert pair[0] == pair[1], (words, i, pair)
        raise AssertionError((words, actual[0], actual[2]))


def fallback(words="list-units --all", **env):
    result = run("./native", words, **env)
    assert result == (88, b"", b""), (words, result[0], result[1][:120], result[2])


commands = [
    "", "list-units", "list-units --all", "list-units --failed --no-legend",
    "--no-pager -a list-units --no-legend", "--failed", "list-unit-files",
    "list-unit-files --no-legend --type=service", "list-unit-files --all",
    "list-units --all -t target", "list-units --type service --state active",
]
commands += [f"list-units --state={s}" for s in (
    "inactive", "active", "plugged", "running", "activating", "failed", "deactivating", "dead",
)]
for command in commands:
    compare(command)

# Ensure that falling back to C collation would be visible in this fixture.
localized = "ru_RU.UTF-8"
assert run("./reference", "list-unit-files", LC_ALL=localized)[1] != run("./reference", "list-unit-files")[1]
for command in commands:
    compare(command, LC_ALL=localized)
print(f"PASS ninit locale ordering, {len(commands)} comparisons in {localized}")

for unsupported in ("--user list-units", "list-units unknown.service", "list-unit-files --bad-option",
                    "list-units -t -Mtest@", "list-units --state --machine=test@", "status"):
    fallback(unsupported)
fallback(LC_ALL="invalid_ZZ.UTF-8")
for mark in (".switching", ".booting"):
    path = root / mark
    path.touch()
    fallback()
    path.unlink()
instance = root / ".instances" / "new@1.service"
instance.mkdir(parents=True)
fallback("list-unit-files")
instance.rmdir()
index.rename(db / "original")
fallback()
(db / "original").rename(index)
listing.unlink()
fallback()
listing.write_text(table + "bad row\n")
fallback()
listing.write_text(table)
snapshot = root / ".sv" / "ready"
saved = snapshot.read_bytes()
snapshot.write_text("partial\n")
fallback()
snapshot.write_bytes(saved)
fragment = db / "units" / "template@1.service"
fragment.write_text("Description=tab\there\n")
fallback()
fragment.unlink()
stamp = Path("timers/disabled.timer")
stamp.touch()
fallback()
os.utime(stamp, (1, 1))
compare("list-units --all")
print(f"PASS ninit listing, {len(rows)} units, {len(commands) + 1} comparisons and shell fallback")
