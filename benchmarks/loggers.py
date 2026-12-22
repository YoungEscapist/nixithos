"""Measure launch through real s6-log readiness, with disposable synthetic services."""
import argparse
import json
import os
from pathlib import Path
import random
import re
import select
import shutil
import statistics
import subprocess as sp
import sys
import tempfile
import time

def prepare(runtime, root, logs):
    script = runtime.read_text().split("\n# A target that is reached", 1)[0]
    assert script.count("'/var/log/s6'") == 3 and "n10 s1000000 T" in script
    assert "mkdir -p --" in script and script.rstrip().endswith("fi")
    path = re.search(r"^  PATH='([^']+)'", script, re.M)[1]
    s6 = shutil.which("s6-log", path=path)
    bash = Path(script.splitlines()[0][2:])
    builtin = bash.parent.parent / "lib/bash/mkdir"
    assert builtin.exists() and s6 and "'" not in str(root)
    console = root / "console-log"
    original = root / "baseline"
    script = script.replace("/var/log/s6", str(logs)).replace("/etc/units/console-log", str(console))
    original.write_text(script + "\nexit 100\n")
    original.chmod(0o755)
    fast = root / "builtin"
    fast.write_text(script.replace('  mkdir -p -- \'' + str(logs) + '\'/"$2"', f"""
  d='{logs}'/"$2"
  if [[ ! -d $d ]]; then
    if [[ -d '{logs}' ]] && enable -f '{builtin}' mkdir; then
      mkdir -- "$d" || command mkdir -p -- "$d"
    else
      command mkdir -p -- "$d"
    fi
  fi"""))
    assert "enable -f" in fast.read_text()
    fast.chmod(0o755)
    native = root / "rust"
    sp.run(["rustc", "--edition=2021", "-O", "-C", "strip=symbols", "-o", native,
            Path(__file__).resolve().parents[1] / "pkgs/unit-runtime/unit-log.rs"], check=True,
           env=dict(os.environ, S6_LOG=s6, LOG_DIR=str(logs), UNIT_RUNTIME=str(original),
                    CONSOLE_LOG=str(console)))
    return [original, fast, native], s6, bash

def batch(cmd, logs, count):
    names = [f"probe-{i}" for i in range(count)]
    children = []
    r, w = os.pipe()
    data, feed = os.pipe()
    # Readiness is a newline written on fd 3 for each logger.
    actions = [(os.POSIX_SPAWN_DUP2, data, 0), (os.POSIX_SPAWN_DUP2, w, 3)]
    try:
        start = time.perf_counter_ns()
        for name in names:
            children.append(os.posix_spawn(cmd, [str(cmd), "log", name], {"PATH":"/no-path"},
                                           file_actions=actions))
        os.close(w)
        w = None
        seen = 0
        while seen < count:
            if not select.select([r], [], [], 5)[0]:
                raise TimeoutError(f"{cmd}: readiness")
            chunk = os.read(r, count)
            if not chunk or chunk.strip(b"\n"):
                raise RuntimeError(f"{cmd}: invalid readiness {chunk!r}")
            seen += len(chunk)
        elapsed = (time.perf_counter_ns() - start) / 1e6
        if count == 1:
            os.write(feed, b"example message\n")
    finally:
        for fd in [r, w, feed, data]:
            if fd is not None:
                os.close(fd)
        statuses = [os.waitpid(pid, 0)[1] for pid in children]
        assert not any(statuses), statuses
    if count == 1:
        assert b"example message" in (logs / names[0] / "current").read_bytes()
    return elapsed

def check(cmds, logs, root):
    for cmd in cmds:
        logs.mkdir()
        sp.run([cmd, "log", "solo", "standalone"], input=b"hello\n", check=True, timeout=15)
        assert b"hello" in (logs / "solo/current").read_bytes()
        sink = root / "sink"
        sink.touch()
        flag = root / "console-log"
        flag.write_text(f"{sink}\n")
        sp.run([cmd, "log", "console", "standalone"], input=b"test\n", check=True, timeout=15)
        assert b"console:" in sink.read_bytes() and b"test" in sink.read_bytes(), sink.read_bytes()
        sink.unlink()
        flag.unlink()
        shutil.rmtree(logs)
    # Directory creation must preserve the permissions of existing parents.
    logs.mkdir(mode=0o700)
    for cmd in cmds:
        before = logs.stat().st_mode
        for _ in range(2):
            batch(cmd, logs, 1)
        assert logs.stat().st_mode == before
    shutil.rmtree(logs)
    for name in ("", ".", "..", "foo/bar", "/tmp"):
        assert sp.run([cmds[2], "log", name], stderr=sp.DEVNULL, timeout=15).returncode == 100

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", type=Path, default="/run/current-system/s6-db/bin/unit-runtime")
    parser.add_argument("--samples", type=int, default=21)
    parser.add_argument("--warm-dirs", action="store_true", help="pre-create service directories")
    args = parser.parse_args()
    rng = random.Random(42)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        logs = root / "logs"
        cmds, s6, bash = prepare(args.runtime, root, logs)
        check(cmds, logs, root)
        results = {"runtime": str(args.runtime.resolve()), "bash": str(bash), "s6": s6,
                   "cpus": sorted(os.sched_getaffinity(0)), "warm_dirs": args.warm_dirs, "samples": args.samples,
                   "rustc": sp.check_output(["rustc", "-V"], text=True).strip(), "ms": {}}
        for size in (1, 52):
            run = results["ms"][size] = {cmd.name: [] for cmd in cmds}
            for i in range(args.samples + 2):
                rng.shuffle(cmds)
                for cmd in cmds:
                    logs.mkdir()
                    if args.warm_dirs:
                        for index in range(size):
                            (logs / f"probe-{index}").mkdir()
                    elapsed = batch(cmd, logs, size)
                    if i >= 2:
                        run[cmd.name].append(elapsed)
                    shutil.rmtree(logs)
            print(size, {k: round(statistics.median(v), 3) for k,v in run.items()}, file=sys.stderr)
        print(json.dumps(results, indent=2))
