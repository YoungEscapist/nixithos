"""Measure both unit-runtime versions on the same short-lived processes."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = "pkgs/unit-runtime/unit-runtime.sh"


def fragments(source, name):
    """Use only the timestamp write and the limit check, never start a unit."""
    record = source.split('  if [[ -e $sd/restart-delay ]]; then', 1)[1].split('  fi\n', 1)[1]
    record = record.split('  # the process group, for killing', 1)[0]
    limit = source.split('  if (( restart )) && (( ', 1)[1].split('  if (( restart )); then', 1)[0]
    return f"""
record_{name}() {{
  local sd=$PWD/{name}
{record}
}}
limit_{name}() {{
  local sd=$PWD/{name} restart=1
  if (( restart )) && (( {limit}
  printf '%s ' "$restart"
}}
"""


def sample(job):
    delay, script = job
    with tempfile.TemporaryDirectory() as work:
        for folder in ("before", "after"):
            (Path(work) / folder).mkdir()
        out = subprocess.check_output(["bash", "-c", script, "probe", str(delay)], cwd=work, text=True)
    start, before, after, end = out.split()
    age = (float(end) - float(start)) * 1000
    if abs(age - 250) < 5:
        raise RuntimeError("sample too close to cutoff, rerun")
    return age, int(before), int(after)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="f50ca46")
    args = parser.parse_args()
    old = subprocess.check_output(["git", "show", f"{args.base}:{RUNTIME}"], cwd=ROOT, text=True)
    new = (ROOT / RUNTIME).read_text()
    script = """set -eu
msg() { :; }
U_START_LIMIT_INTERVAL_MS=250
U_START_LIMIT_BURST=1
"""
    script += new[new.index("start_time_ms() {"):new.index("cmd_run() {")]
    script += fragments(old, "before") + fragments(new, "after")
    script += """
printf '%s ' "$EPOCHREALTIME"
record_before
record_after
sleep "$1"
limit_before
limit_after
echo "$EPOCHREALTIME"
"""
    jobs = []
    with ThreadPoolExecutor(max_workers=12) as pool:
        for _ in range(50):
            for delay in (0.100, 0.350):
                jobs.append(pool.submit(sample, (delay, script)))
            time.sleep(0.1)
    results = [job.result() for job in jobs]
    for expected in (0, 1):
        group = [r for r in results if (r[0] > 250) == expected]
        ages = [r[0] for r in group]
        errors = [sum(r[i] != expected for r in group) for i in (1, 2)]
        print(f"expected restart={expected}, n={len(group)}, elapsed={min(ages):.1f}..{max(ages):.1f} ms,"
              f" errors before={errors[0]} after={errors[1]}")
    if any(after != (age > 250) for age, _, after in results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
