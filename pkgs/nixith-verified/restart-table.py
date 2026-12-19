"""Materialize the supervised restart decision. Stops and limits are external."""
from itertools import product
from pathlib import Path
import subprocess
import sys


def build(engine):
    # The low five bits encode clean, signal, prevent, force, requested, in
    # descending significance. Keep this order in sync with cmd_finish.
    rows, expected = [], []
    for mode in range(5):
        for clean, signal, prevent, force, requested in product(range(2), repeat=5):
            rows.append(f"restart {mode} {clean} {signal} 1 {prevent} {force} {requested} 0\n")
            normal = (False, True, clean, not clean, signal)[mode]
            retry = requested or force or (not prevent and normal)
            expected.append(str(int(retry)))
    result = subprocess.run([engine], input="".join(rows), text=True, capture_output=True,
                            check=True, timeout=30)
    answers = result.stdout.splitlines()
    if answers != expected:
        raise ValueError("Rattle restart decisions disagree with the reference policy")
    return "".join(answers)


if __name__ == "__main__":
    Path(sys.argv[2]).write_text(build(sys.argv[1]) + "\n")
