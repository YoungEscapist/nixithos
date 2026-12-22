"""Measure two unitc revisions using identical inputs. Fail on any output change."""
import argparse
import hashlib
from pathlib import Path
import statistics
import subprocess as sp
import sys
import tempfile
import time

def tree(path):
    return {str(p.relative_to(path)): (p.stat().st_mode, hashlib.sha256(p.read_bytes()).digest())
            for p in path.rglob("*") if p.is_file()}

def run(script, init, units, native, check=False):
    with tempfile.TemporaryDirectory() as work:
        out = Path(work) / "out"
        cmd = [sys.executable, script, "--units", units, "--init", init,
               "--out", out, "--final-out", "/run/units/.db", "--runtime", "/run/units/.db/bin/unit-runtime",
               "--supervise", "/run/units/.db/bin/unit-supervise", "--bash", "/bin/sh",
               "--native", native, "--execlineb", "/bin/execlineb"]
        t = time.perf_counter()
        sp.run(cmd, check=True, stdout=sp.DEVNULL, stderr=sp.PIPE)
        elapsed = (time.perf_counter() - t) * 1000
        return tree(out) if check else elapsed

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("--after", type=Path, default=Path(__file__).resolve().parents[1] / "pkgs/unitc/unitc.py")
    parser.add_argument("--units", required=True, type=Path)
    parser.add_argument("--native", required=True, type=Path)
    parser.add_argument("--init", default="dinit")
    parser.add_argument("--trials", type=int, default=11)
    args = parser.parse_args()
    pair = (args.before, args.after)
    common = args.init, args.units, args.native
    a, b = [run(s, *common, check=True) for s in pair]
    if a != b:
        raise ValueError([f for f in set(a) | set(b) if a.get(f) != b.get(f)][:10])
    print(len(a), "output files match")
    samples = {s: [] for s in pair}
    for i in range(args.trials):
        for s in pair[::1 if i % 2 == 0 else -1]:
            samples[s].append(run(s, *common))
    for script, values in samples.items():
        print(script, round(statistics.median(values), 2), "ms", [round(x, 2) for x in values])
