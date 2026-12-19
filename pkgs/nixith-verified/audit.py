"""Read-only comparison of NixithOS decisions with the checked Rattle policies."""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess
import sys

ENGINE = "@engine@"
CHANGES = (None, "same", "rerun", "idle", "reload", "keep", "stop-start", "restart", "stop")
OUTCOMES = ("on-trial", "rolled-back", "not-good", "good-trial", "good")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def decide(requests):
    payload = "".join(op + " " + " ".join(str(int(x)) for x in args) + "\n"
                      for op, *args in requests)
    run = subprocess.run([ENGINE], input=payload, text=True, capture_output=True, check=True)
    results = [int(x) for x in run.stdout.splitlines()]
    require(len(results) == len(requests), "incomplete policy response")
    return results


def bits(fields):
    require(all(x in ("0", "1") for x in fields), "invalid flag")
    return list(map(int, fields))


def plan(lines):
    changes, starts, totals = {}, {}, {}
    actions = Counter()
    header = None
    for line in lines:
        tag, *row = line.rstrip("\n").split("\t")
        if tag == "#facts-v1":
            require(header is None and len(row) == 2, "invalid header")
            header = tuple(map(int, row))
        elif tag == "#change":
            name, *flags = row
            require(name and name not in changes, f"invalid or duplicate unit {name}")
            present, same, once, active, reload, restart, stop = bits(flags)
            special = name.endswith((".target", ".device"))
            changes[name] = ("change", present, same, once, active, special, reload, restart, stop)
        elif tag == "#start":
            name, kind, boot, missing = row
            require(name and name not in starts, f"invalid or duplicate candidate {name}")
            starts[name] = ("start", *bits((boot, missing)), kind in ("target", "device"))
        elif tag in ("same", "idle"):
            require(tag not in totals and len(row) == 2, f"invalid {tag} count")
            totals[tag] = int(row[0])
        elif tag == "#note":
            raise ValueError("no comparable plan: " + " ".join(row))
        else:
            require(tag in (*CHANGES, "start") and len(row) >= 2, f"unknown plan row {tag}")
            actions[tag, row[0]] += 1
    require(header == (len(changes), len(starts)), "missing or incomplete plan --facts")
    for name, request in changes.items():
        require(request[1] == (name in starts), f"inconsistent presence for {name}")
    results = decide([*changes.values(), *starts.values()])
    predicted = Counter()
    counts = {"same": 0, "idle": 0}
    for name, code in zip(changes, results):
        label = CHANGES[code]
        if label in counts:
            counts[label] += 1
        elif label:
            predicted[label, name] += 1
    for name, start in zip(starts, results[len(changes):]):
        if start:
            predicted["start", name] += 1
    require(counts == totals, f"expected {counts}, observed {totals}")
    require(actions == predicted,
            f"missing {list((predicted-actions).elements())}, extra {list((actions-predicted).elements())}")
    return f"PASS plan: {len(changes)} old, {len(starts)} new, {actions.total()} actions, " \
           f"{counts['same']} unchanged, {counts['idle']} idle"


def graph(db):
    data = json.loads((db / "ordering.json").read_text())
    ranks = {}
    for line in (db / "ranks.tsv").read_text().splitlines():
        value, name = line.split("\t")
        require(name not in ranks and 1 <= int(value) <= 2**32-1, f"bad rank for {name}")
        ranks[name] = int(value)
    require(sorted(ranks) == data["atoms"] and ranks, "atom inventory differs from ranks.tsv")
    edges = {}
    for a, b, hard, strength in data["original"]:
        require(a in ranks and b in ranks and (a, b) not in edges, f"invalid edge {a} -> {b}")
        require(type(hard) is bool and type(strength) is int and 0 <= strength <= 4, "bad edge")
        edges[a, b] = (hard, strength)
    warnings, comparisons = [], []
    for a, b, cycle in data["dropped"]:
        require(len(cycle) >= 2 and cycle[0] == cycle[-1] and
                len(set(cycle[:-1])) == len(cycle)-1, "invalid cycle witness")
        path = list(zip(cycle, cycle[1:]))
        require(all(edge in edges for edge in path), "cycle contains an absent edge")
        require((a, b) in path, "dropped edge does not belong to this cycle")
        for edge in path:
            if edge != (a, b):
                comparisons.append(("preferred", edges[a, b][1], edges[edge][1], (a, b) < edge))
        if edges.pop((a, b))[0]:
            warnings.append(f"required dependency dropped: {a} -> {b}")
    expected = [[a, b, hard] for (a, b), (hard, _) in sorted(edges.items())]
    require(expected == data["remaining"], "missing, extra or reclassified dependencies")
    if comparisons:
        require(all(decide(comparisons)), "wrong cycle edge dropped")
    results = decide([("ordered", ranks[a], ranks[b]) for a, b in edges])
    for (a, b), valid in zip(edges, results):
        require(valid, f"rank violation: {a} ({ranks[a]}) requires {b} ({ranks[b]})")
    require(not warnings, "; ".join(warnings))
    return f"PASS graph: {len(ranks)} atoms, {len(edges)} edges, cycles resolved: {len(data['dropped'])}"


def boot(args):
    trial = args.trial != "none"
    require(not args.pending or args.trial == "other", "--pending requires --trial other")
    code, = decide([("assessment", trial, args.trial == "running", args.pending, args.ready)])
    outcome = OUTCOMES[code]
    restore, = decide([("restore", outcome == "rolled-back", args.profile_is_trial, args.has_generation)])
    if args.observed:
        require(outcome == args.observed, f"expected {outcome}, observed {args.observed}")
    return f"{outcome} restore-profile={restore}"


def snapshots(args):
    ids = sorted(set(args.ids))
    require(len(ids) == len(args.ids) and min(ids) >= 0, "invalid snapshot IDs")
    protected = set(args.protect)
    require(protected <= set(ids), "unknown protected snapshot")
    require(1 <= args.keep < 2**32, "invalid retention count")
    rows = [("prune", len(ids)-1-i, args.keep, n in protected) for i, n in enumerate(ids)]
    return "prune candidates: " + " ".join(str(n) for n, drop in zip(ids, decide(rows)) if drop)


RESTART_MODES = {"no": 0, "always": 1, "on-success": 2, "on-failure": 3,
                 "on-abnormal": 4, "on-abort": 4}


def restart(args):
    require(all(0 <= n < 2**32 for n in (args.interval_ms, args.burst, *args.age_ms)),
            "interval, burst and ages must be unsigned 32-bit integers")
    count = sum(decide([("recent", age, args.interval_ms) for age in args.age_ms]))
    limited, = decide([("limited", count, args.burst, args.interval_ms > 0)])
    retry, = decide([("restart", RESTART_MODES[args.mode], args.result == "success",
                      args.result == "signal", not args.stopped, args.prevent,
                      args.force, args.requested, limited)])
    decision = "restart" if retry else "stop"
    if args.observed:
        require(decision == args.observed, f"expected {decision}, observed {args.observed}")
    return f"{decision} recent={count} limited={limited}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("plan", help="compare switch-to-configuration plan --facts from stdin")
    p.set_defaults(run=lambda args: plan(sys.stdin))
    p = commands.add_parser("graph", help="check a unitc --audit-graph output directory")
    p.add_argument("db", type=Path)
    p.set_defaults(run=lambda args: graph(args.db))
    p = commands.add_parser("boot", help="predict an assessment, optionally check an observed result")
    p.add_argument("--trial", required=True, choices=["none", "running", "other"])
    p.add_argument("--ready", action=argparse.BooleanOptionalAction, required=True)
    p.add_argument("--pending", action="store_true")
    p.add_argument("--profile-is-trial", action="store_true")
    p.add_argument("--has-generation", action="store_true")
    p.add_argument("--observed", choices=OUTCOMES)
    p.set_defaults(run=boot)
    p = commands.add_parser("snapshots", help="preview retention on supplied numeric IDs")
    p.add_argument("ids", nargs="+", type=int)
    p.add_argument("--keep", required=True, type=int)
    p.add_argument("--protect", action="append", type=int, default=[])
    p.set_defaults(run=snapshots)
    p = commands.add_parser("restart", help="predict a unit-runtime restart from supplied start ages")
    p.add_argument("--mode", choices=RESTART_MODES, required=True, help="Restart= value")
    p.add_argument("--result", choices=("success", "exit-code", "signal", "timeout"), required=True)
    p.add_argument("--interval-ms", type=int, default=10000, help="window in ms (default 10000)")
    p.add_argument("--burst", type=int, default=5, help="start limit (default 5)")
    p.add_argument("--age-ms", action="append", type=int, required=True,
                   help="age of one start in ms, repeat for each start including the latest")
    p.add_argument("--stopped", action="store_true", help="supervisor no longer wants the unit up")
    p.add_argument("--prevent", action="store_true", help="RestartPreventExitStatus matched")
    p.add_argument("--force", action="store_true", help="RestartForceExitStatus matched")
    p.add_argument("--requested", action="store_true", help="explicit restart request")
    p.add_argument("--observed", choices=("restart", "stop"))
    p.set_defaults(run=restart)
    args = parser.parse_args()
    try:
        print(args.run(args))
    except (ValueError, KeyError, TypeError, IndexError, OSError, subprocess.SubprocessError) as error:
        parser.exit(1, f"nixith-verified: {error}\n")


if __name__ == "__main__":
    main()
