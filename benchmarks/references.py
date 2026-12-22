"""Time dependency replacement on a local Nix store package without installing it."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess as sp
import tempfile
import time


def sed_program(pairs):
    """Literal ASCII and UTF-16LE rules used by the shell builder."""
    for old, new in pairs:
        old, new = Path(old).name, Path(new).name
        if len(old) != len(new) or any(
            not re.fullmatch(r"[a-z0-9]{32}-[a-zA-Z0-9+._?=-]+", s) for s in (old, new)
        ):
            raise ValueError(f"expected equal-length store names, got {old} and {new}")
        sizes = [len(old), 32] if old[32:] != new[32:] else [32]
        for size in sizes:
            for sep in ("", r"\x00"):
                pattern = sep.join(old[:size]).replace(".", "[.]")
                yield f"s|{pattern}|{sep.join(new[:size])}|g\n"


def pipeline(stages, source=None, target=None):
    """Close the parent's copies of pipe ends and check every stage."""
    children = []
    try:
        for i, stage in enumerate(stages):
            dest = target if i == len(stages) - 1 else sp.PIPE
            child = sp.Popen(stage, stdin=source, stdout=dest)
            if children:
                source.close()
            children.append(child)
            source = child.stdout
        for child in reversed(children):
            if child.wait():
                raise sp.CalledProcessError(child.returncode, child.args)
    finally:
        for child in children:
            if child.poll() is None:
                child.kill()
                child.wait()


def measure(pairs, rewriter, root, trials, whole):
    if not pairs:
        raise ValueError("the first pair must name the input package")
    src = pairs[0][0]
    sed = root / "rules"
    sed.write_text("".join(sed_program(pairs)))
    paths = [path for pair in pairs for path in pair]
    programs = {"sed": ["sed", "-f", sed], "rust": [rewriter, *paths]}
    dump = ["nix-store", "--dump", src]
    expected = root / "expected.nar"
    with expected.open("wb") as out:
        pipeline([dump, programs["sed"]], target=out)
    pipeline([dump, programs["rust"], ["cmp", "-", expected]])
    raw = root / "input.nar"
    if not whole:
        with raw.open("wb") as out:
            sp.run(dump, stdout=out, check=True)
    samples = {"sed": [], "rust": []}
    for i in range(trials):
        for name in (reversed(programs) if i % 2 else programs):
            cmd = programs[name]
            if whole:
                with tempfile.TemporaryDirectory(dir=root) as work:
                    out = Path(work) / "tree"
                    start = time.perf_counter_ns()
                    pipeline([dump, cmd, ["nix-store", "--restore", out]])
                    elapsed = time.perf_counter_ns() - start
                    pipeline([["nix-store", "--dump", out], ["cmp", "-", expected]])
            else:
                with raw.open("rb") as inp:
                    start = time.perf_counter_ns()
                    sp.run(cmd, stdin=inp, stdout=sp.DEVNULL, check=True)
                    elapsed = time.perf_counter_ns() - start
            samples[name].append(round(elapsed / 1e6, 3))
    return samples


if __name__ == "__main__":
    os.environ["LC_ALL"] = "C"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rewriter", type=Path, help="path of the compiled rewrite-references executable")
    parser.add_argument("pairs", type=Path, help="JSON list of [old, new] pairs, input package first")
    parser.add_argument("--trials", type=int)
    parser.add_argument("--filter-only", action="store_true", help="use a pre-dumped NAR and discard the output")
    args = parser.parse_args()
    if args.trials is not None and args.trials < 1:
        parser.error("--trials must be positive")
    pairs = json.loads(args.pairs.read_text())
    with tempfile.TemporaryDirectory() as work:
        result = measure(pairs, args.rewriter.resolve(), Path(work),
                         args.trials or (6 if args.filter_only else 4), not args.filter_only)
    print(json.dumps(result))
