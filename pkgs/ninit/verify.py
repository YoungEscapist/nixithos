"""Validate the exact dependency ranks shipped to PID 1 with the Rattle engine."""
from itertools import product
from pathlib import Path
import subprocess
import sys


def verify(engine, plan):
    lines = Path(plan).read_bytes().decode().rstrip("\n").split("\n")
    if not lines or lines[0] != "ninit-1":
        raise ValueError("invalid ninit plan")
    ranks = {}
    edges = []
    for line in lines[1:]:
        name, rank, _, _, _, _, _, deps, *_ = line.split("\0")
        if name in ranks:
            raise ValueError("duplicate " + name)
        ranks[name] = int(rank)
        edges.extend((name, d[1:]) for d in deps.split())
    cases = list(product((0, 1), repeat=3))
    queries = [f"dispatch {w} {p} {f}" for w, p, f in cases]
    queries.extend(f"ordered {ranks[a]} {ranks[b]}" for a, b in edges)
    reply = subprocess.run([engine], input="\n".join(queries) + "\n", text=True,
                           capture_output=True, timeout=60, check=True).stdout.splitlines()
    table = [str(0 if not w else 2 if f else 0 if p else 1) for w, p, f in cases]
    if reply != table + ["1"] * len(edges):
        raise ValueError("Rattle rejected a dependency or scheduling decision")
    Path(plan).with_name("dispatch").write_text("".join(table))
    # Fixed bit order matches switch.rs and the Rattle function signatures.
    cases = [verb + " " + " ".join(map(str, flags)) for verb, width in (("change", 8), ("start", 3))
             for flags in product((0, 1), repeat=width)]
    values = subprocess.run([engine], input="\n".join(cases) + "\n", text=True,
                            capture_output=True, timeout=60, check=True).stdout.splitlines()
    if len(values) != 264:
        raise ValueError("incomplete switch table")
    Path(plan).with_name("changes").write_bytes(bytes(map(int, values)))
    print(f"ninit: verified {len(edges)} edges and all {len(table)} dispatch cases")


if __name__ == "__main__":
    verify(*sys.argv[1:])
