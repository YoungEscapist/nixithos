"""Integration checks with synthetic service, boot and snapshot state only."""
from itertools import product
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import audit


def run(*args, **kwargs):
    return subprocess.run(args, text=True, capture_output=True, check=True, **kwargs).stdout


def rejects(fn, *args):
    try:
        fn(*args)
    except ValueError:
        return
    raise AssertionError("incorrect data accepted")


def decisions():
    rows, expected = [], []
    for flags in product(range(2), repeat=8):
        present, same, once, active, special, reload, restart, stop = flags
        rows.append(("change", *flags))
        if not present:
            expected.append(8 if active else 0)
        elif same:
            expected.append(1)
        elif once:
            expected.append(2)
        elif not active or special:
            expected.append(0 if active else 3)
        else:
            expected.append(4 if reload else 5 if not restart else 6 if stop else 7)
    for a, b, c in product(range(2), repeat=3):
        rows.extend([("start", a, b, c), ("restore", a, b, c)])
        expected.extend([a and b and not c, a and b and c])
    for trial, matches, pending, ready in product(range(2), repeat=4):
        rows.append(("assessment", trial, matches, pending, ready))
        if trial and not matches:
            expected.append(0 if pending else 1)
        else:
            expected.append(2 if not ready else 3 if trial else 4)
    for a, b in product((0, 1, 2, 2**32-1), repeat=2):
        rows.extend([("ordered", a, b), ("prune", a, b, 0), ("prune", a, b, 1)])
        expected.extend([a > b, b > 0 and a >= b, False])
    for a, b, first in product(range(5), range(5), range(2)):
        rows.append(("preferred", a, b, first))
        expected.append(a < b or (a == b and first))
    assert audit.decide(rows) == expected
    for bad in ("change 1", "start 1 1 2", "ordered -1 0", "ordered 4294967296 0", "prune 1 1 1 1"):
        assert subprocess.run([audit.ENGINE], text=True, input=bad+"\n").returncode == 2
    print("PASS", len(rows), "policy cases and invalid input")


def switches(folder):
    old, new = folder/"old", folder/"s6-db"
    for db in (old, new):
        (db/"dinit").mkdir(parents=True)
        (db/"unit-data").mkdir()
    state = folder/"run/units"
    state.mkdir(parents=True)
    (state/".db").symlink_to(old)
    listing, before, after, index = [], [], [], []
    for label in ("same", "stop", "rerun", "idle", "reload", "keep", "stop-start",
                  "restart", "start", "ignored", "partial"):
        name = label + (".target" if label == "ignored" else ".service")
        restart, reload, stop = int(label != "keep"), int(label == "reload"), int(label != "restart")
        if label != "start":
            before.append(f"{name}\told\t1\t0\t1\t{label}\n")
        if label != "stop":
            digest = "old" if label in ("same", "partial") else "new"
            after.append(f"{name}\t{digest}\t{restart}\t{reload}\t{stop}\t{label}\n")
            kind = "target" if label == "ignored" else "service"
            mode = "oneshot" if label == "rerun" else "simple"
            boot = int(label in ("rerun", "start", "partial"))
            atoms = "partial partial-log" if label == "partial" else label
            index.append(f"{name}\t{kind}\t{mode}\t1\t{boot}\t{label}\t{atoms}\t{atoms}\n")
        if label not in ("idle", "start"):
            listing.append("[{+}     ] " + label)
            (state/name).mkdir()
            (state/name/"state").write_text("active\n")
    (old/"switch.tsv").write_text("".join(before))
    (new/"switch.tsv").write_text("".join(after))
    (new/"index.tsv").write_text("".join(index))
    (new/"ranks.tsv").write_text("1\tstart\n")
    (folder/"listing").write_text("\n".join(listing)+"\n")
    fake = folder/"dinitctl"
    fake.write_text("#!"+shutil.which("bash")+'\ncat "$TOPLEVEL/listing"\n')
    fake.chmod(0o755)
    script = folder/"plan"
    script.write_text(Path(os.environ["switchScript"]).read_text()
                      .replace("/run/", str(folder)+"/run/").replace("@path@", str(folder)))
    env = dict(os.environ, TOPLEVEL=str(folder))
    plain = run("bash", script, "plan", env=env)
    trace = run("bash", script, "plan", "--facts", env=env)
    assert plain == "".join(x for x in trace.splitlines(True) if not x.startswith("#"))
    assert set(line.split("\t")[0] for line in plain.splitlines()) == set(audit.CHANGES[1:]) | {"start"}
    assert "start\tpartial.service\t" in plain
    print(audit.plan(trace.splitlines()))
    rejects(audit.plan, trace.replace("reload\treload.service", "restart\treload.service").splitlines())
    rejects(audit.plan, plain.splitlines())
    rejects(audit.plan, trace.splitlines()[:-1])


def graphs(folder):
    units = folder/"units"
    units.mkdir()
    (units/"default.target").write_text("[Unit]\nWants=a.service b.service\n")
    for a, b in (("a", "b"), ("b", "a")):
        (units/f"{a}.service").write_text(
            f"[Unit]\nDefaultDependencies=no\nAfter={b}.service\n[Service]\nExecStart=/bin/true\n")
    for init in ("s6", "dinit", "runit", "openrc", "finit"):
        db = folder/init
        args = [sys.executable, os.environ["unitc"], "--init", init, "--units", units,
                "--runtime", "/test/runtime", "--supervise", "/test/supervise",
                "--bash", "/bin/bash", "--out", db, "--audit-graph"]
        run(*args)
        graph_file = db/"ordering.json"
        graph = json.loads(graph_file.read_text())
        assert graph["dropped"]
        rerun = folder/(init + "-again")
        run(*args[:-2], rerun, "--audit-graph", env=dict(os.environ, PYTHONHASHSEED="27"))
        for file in ("ordering.json", "ranks.tsv"):
            assert (db/file).read_bytes() == (rerun/file).read_bytes()
        print(init, audit.graph(db))
        ranks = db/"ranks.tsv"
        saved = ranks.read_text()
        ranks.write_text("".join(f"1\t{a}\n" for a in graph["atoms"]))
        rejects(audit.graph, db)
        ranks.write_text(saved)
        a, b, cycle = graph["dropped"][0]
        graph["dropped"][0] = [b, a, cycle]
        graph_file.write_text(json.dumps(graph))
        rejects(audit.graph, db)
        graph["dropped"][0] = [a, b, cycle]
        graph["remaining"].pop()
        graph_file.write_text(json.dumps(graph))
        rejects(audit.graph, db)
    for a in ("a", "b"):
        p = units/f"{a}.service"
        p.write_text(p.read_text().replace("After=", "Requires="))
    db = folder/"hard"
    run(*args[:-2], db, "--audit-graph")
    rejects(audit.graph, db)


def boot(folder):
    # Exercise the actual good_body branches, redirecting all paths and
    # replacing loader calls before invocation. Never run the script's CLI.
    source = Path(os.environ["bootScript"]).read_text()
    body = source[source.index("good_body() {"):source.index("# (what the end")]
    script = folder/"assess"
    script.write_text(body.replace("/run/", "$PWD/run/") + """
p=mock
STATE=$PWD/status
PROFILES=$PWD/profiles
required=(db.service)
lock() { :; }
describe() { echo "$1"; }
say() { :; }
klog() { :; }
gen_of() { if [[ $HAS_GEN == 1 ]]; then echo 7; fi; }
sget() { if [[ $2 == toplevel ]]; then echo "$TRIAL"; fi; }
backend() { [[ $1 != pending || $PENDING == 1 ]]; }
good_body
echo "$outcome"
""")
    (folder/"run/units/db.service").mkdir(parents=True)
    (folder/"profiles").mkdir()
    (folder/"running").mkdir()
    (folder/"run/booted-system").symlink_to(folder/"running")
    profile = folder/"profiles/system"
    trials = ("", str(folder/"running"), str(folder/"other"))
    for trial, pending, ready, points, gen in product(trials, *([range(2)] * 4)):
        (folder/"run/units/db.service/state").write_text("active" if ready else "failed")
        profile.unlink(missing_ok=True)
        profile.symlink_to(folder/("other" if points else "running"))
        env = dict(os.environ, TRIAL=trial, PENDING=str(pending), HAS_GEN=str(gen))
        actual = run("bash", script, cwd=folder, env=env)
        code, restore = audit.decide([("assessment", bool(trial), trial == str(folder/"running"),
                                      pending, ready), ("restore", actual.strip()=="rolled-back", points, gen)])
        assert actual.strip() == audit.OUTCOMES[code]
        assert restore == (os.readlink(profile) == "system-7-link")
    print("PASS boot assessment and profile restoration, 48 isolated scenarios")


def snapshots():
    source = Path(os.environ["snapshotScript"]).read_text()
    body = source[source.index("prune() {"):source.index("[[ $(id -u)")]
    script = body + """
ids() { printf '%s\\n' 1 4 9 10 50; }
delete_one() { echo "$1"; }
keep=$1
prune
"""
    for keep in (1, 3, 5, 6):
        actual = run("bash", "-c", script, "prune", str(keep)).splitlines()
        ids = [1, 4, 9, 10, 50]
        decisions = audit.decide([("prune", n, keep, 0) for n in reversed(range(len(ids)))])
        assert actual == [str(i) for i, d in zip(ids, decisions) if d]
    print("PASS snapshot retention with simulated deletion")


decisions()
for test in (switches, graphs, boot):
    with tempfile.TemporaryDirectory() as tmp:
        test(Path(tmp).resolve())
snapshots()


def interfaces():
    rows = [("disk", size, *flags) for size in (0, 2047, 2048, 2049, 2**32-1)
            for flags in product(range(2), repeat=4)]
    rows += [("layout", *flags) for flags in product(range(2), repeat=6)]
    rows += [("confirm", *flags) for flags in product(range(2), repeat=4)]
    rows += [("page", i, n, direction) for n in (1, 2, 7, 32, 2**32-1)
             for i in sorted({0, n//2, n-1}) for direction in (0, 1)]
    payload = "".join(" ".join(map(str, row)) + "\n" for row in rows)
    rust = list(map(int, run("./predicates", input=payload).splitlines()))
    assert audit.decide(rows) == rust
    for bad in ("page 0 0 1", "page 7 7 0", "disk 2048 1 1 0 2", "restart 5 0 0 0 0 0 0 0"):
        assert subprocess.run([audit.ENGINE], text=True, input=bad+"\n").returncode == 2
    print("PASS", len(rows), "installer and nixtui decisions against Rust")


def installer():
    # The backend can only print its plan here. Never use a real device.
    body = Path(os.environ["installerScript"]).read_text().split("# --- 2. the configuration")[0]
    for mode, firmware, encrypt in product(("erase", "manual"), ("efi", "bios", "bad"), range(2)):
        env = dict(os.environ, NI_MODE=mode, NI_FIRMWARE=firmware, NI_ENCRYPT=str(encrypt),
                   NI_DISK="/dev/example", NI_DRY="1")
        proc = subprocess.run(["bash", "-c", body], env=env, text=True, capture_output=True)
        allowed = firmware != "bad" and audit.decide([
            ("layout", mode == "erase", firmware == "efi", encrypt, 1, 1, 1)])[0]
        assert (proc.returncode == 0) == bool(allowed), (mode, firmware, encrypt, proc.stdout)
        assert ("wipefs" in proc.stdout) == (allowed and mode == "erase")
    print("PASS 12 dry-run disk plans")


def runtime(folder):
    # Exercise unit-runtime's policy and start-limit branches in a fresh directory.
    source = Path(os.environ["runtimeScript"]).read_text()
    helper = source[source.index("in_list() {"):source.index("cmd_finish() {")]
    policy = source[source.index("  if [[ $wanted != true ]]; then", source.index("cmd_finish() {")):]
    policy = policy[:policy.index('  if (( restart )); then')]
    clock = source[source.index("start_time_ms() {"):source.index("cmd_run() {")]
    script = clock + helper + """
sd=$PWD
msg() { [[ $1 != *unavailable* || ${allow_fallback:-0} == 1 ]] || exit 5; }
cgroup_remove() { :; }
set_state() { echo 0; }
decision() {
  local U_RESTART=$1 clean=$2 result=$3 wanted=$4 requested=$7 signame=ABRT code=1
  local U_PREVENT_CODES=() U_FORCE_CODES=() U_PREVENT_SIGNALS=() U_FORCE_SIGNALS=()
  local U_START_LIMIT_INTERVAL_MS=60000 U_START_LIMIT_BURST=2
  if [[ $result == signal ]]; then code=256; fi
  if (( $5 )); then U_PREVENT_CODES=(1); U_PREVENT_SIGNALS=(ABRT); fi
  if (( $6 )); then U_FORCE_CODES=(1); U_FORCE_SIGNALS=(ABRT); fi
  echo "$EPOCHSECONDS" > starts
  if (( $8 )); then echo "$EPOCHSECONDS" >> starts; fi
""" + policy + """
  echo "$restart"
}
while read -r mode clean result wanted prevent force requested limited; do
  (decision "$mode" "$clean" "$result" "$wanted" "$prevent" "$force" "$requested" "$limited")
done
"""
    rows, lines = [], []
    for mode, label in enumerate(("no", "always", "on-success", "on-failure", "on-abnormal", "on-abort")):
        for result in ("success", "exit-code", "signal", "timeout"):
            clean, signal = int(result == "success"), int(result == "signal")
            for wanted, prevent, force, requested, limited in product(range(2), repeat=5):
                rows.append(("restart", min(mode, 4), clean, signal, wanted, prevent, force, requested, limited))
                lines.append(f"{label} {clean} {result} {'true' if wanted else 'false'} "
                             f"{prevent} {force} {requested} {limited}\n")
    expected = audit.decide(rows)
    for table in ("", os.environ["restartTable"]):
        program = script.replace("@restartPolicy@", table)
        actual = run("bash", "-c", program, cwd=folder, input="".join(lines))
        assert list(map(int, actual.splitlines())) == expected
    print("PASS", len(rows), "restart cases with both built-in and Rattle policies")

    # A synthetic answer different from the built-in policy proves this path
    # actually consumes the table. Limits and explicit stops still win.
    stub = folder / "test-table"
    samples = ("no 0 exit-code true 0 0 0 0\n"
               "always 0 exit-code true 0 0 0 0\n"
               "always 0 exit-code true 0 0 0 1\n"
               "always 0 exit-code false 0 0 1 0\n")
    for data, answers in ((None, "0100"), ("1" * 160, "1100"), ("0" * 160, "0000"),
                          ("x" * 160, "0100"), ("1" * 159, "0100"), ("1" * 161, "0100")):
        if data is not None:
            stub.write_text(data)
        actual = run("bash", "-c", script.replace("@restartPolicy@", str(stub)),
                     cwd=folder, input=samples, env=dict(os.environ, allow_fallback="1"))
        assert "".join(actual.splitlines()) == answers
    print("PASS table decisions, explicit stop and burst overrides, missing or invalid table fallback")

    # Freeze the Bash clock 50 ms into a second. Exercise both sides of
    # the boundary, mixed old/new state, and several starts in the same ms.
    record = source[source.index("  local started_ms"):source.index("  # the process group, for killing")]
    window = policy[policy.index("  if (( restart )) && (( "):]
    probe = clock + """
start_time_ms live
[[ $live == "$EPOCHSECONDS"??? || $live == "$((EPOCHSECONDS - 1))"??? ]] || exit 1
unset EPOCHREALTIME
sd=$PWD
msg() { :; }
check_window() {
  local U_START_LIMIT_INTERVAL_MS=$1 U_START_LIMIT_BURST=$2 restart=1
  shift 2
  : > starts
  for EPOCHREALTIME in "$@"; do
    if [[ $EPOCHREALTIME == legacy ]]; then echo 1700000000 >> starts; continue; fi
""" + record + """
  done
  EPOCHREALTIME=1700000001.050999
""" + window + """
  echo "$((1 - restart))"
}
while read -r line; do check_window $line; done
"""
    cases = []
    for interval, burst in product((0, 1, 49, 50, 100, 249, 250, 1049, 1050), range(6)):
        for ages in ([100], [0, 0, 1], [49, 50, 250, 1050]):
            times = []
            for age in sorted(ages, reverse=True):
                seconds, ms = divmod(1700000001050 - age, 1000)
                times.append("legacy" if age == 1050 else f"{seconds}.{ms:03d}000")
            cases.append((interval, burst, ages, times))
    lines = [f"{i} {b} {' '.join(times)}\n" for i, b, _, times in cases]
    actual = run("bash", "-c", probe, cwd=folder, input="".join(lines))
    flags = iter(audit.decide([("recent", age, i) for i, _, ages, _ in cases for age in ages]))
    limits = [("limited", sum(next(flags) for _ in ages), b, i > 0) for i, b, ages, _ in cases]
    expected = audit.decide(limits)
    assert expected == [int(i > 0 and 0 < b <= sum(age <= i for age in ages))
                        for i, b, ages, _ in cases]
    observed = list(map(int, actual.splitlines()))
    assert len(observed) == len(cases)
    for case, got, want in zip(cases, observed, expected):
        assert got == want, (case, got, want)
    print("PASS", len(cases), "start limit windows against Bash")

    # The previous generation compares each line with EPOCHSECONDS. A
    # millisecond value there would stay in its window for thousands of years.
    rollback = clock + """
unset EPOCHREALTIME
sd=$PWD
msg() { :; }
check() {
  local restart=1 U_START_LIMIT_INTERVAL_MS=10000 U_START_LIMIT_BURST=4
  : > starts
  EPOCHREALTIME=1700000000.950000
""" + record + window + """
  [[ $(< starts) == 1700000000 && $(< starts-ms) == 1700000000950 ]] || exit 1
  # The old runtime appends seconds and forgets the first entry after 10s.
  echo 1700000012 >> starts
  local t count=0
  while read -r t; do
    if (( t >= 1700000012 - 10 )); then count=$((count + 1)); fi
  done < starts
  [[ $count == 1 ]] || exit 2
  # An intermediate runtime wrote only ms. Normalize it during upgrade.
  echo 1700000000950 > starts
  rm -f starts-ms
""" + window + """
  [[ $(< starts) == 1700000000 && $(< starts-ms) == 1700000000950 ]] || exit 3
  # A reset by a legacy system must also invalidate the precision file.
  rm -f starts
  EPOCHREALTIME=1700000001.100000
""" + record + """
  [[ $(< starts) == 1700000001 && $(< starts-ms) == 1700000001100 ]]
}
check
"""
    run("bash", "-c", rollback, cwd=folder)
    print("PASS seconds rollback, ms migration and reset")

    cli = [sys.executable, audit.__file__, "restart", "--mode", "on-failure",
           "--result", "exit-code", "--age-ms", "100", "--interval-ms", "250"]
    assert run(*cli, "--burst", "1", "--observed", "stop") == "stop recent=1 limited=1\n"
    assert run(*cli, "--prevent", "--force") == "restart recent=1 limited=0\n"
    assert run(*cli, "--stopped", "--requested").startswith("stop ")
    assert run(*cli, "--age-ms", "100", "--burst", "2").startswith("stop recent=2")
    for option in (("--observed", "stop"), ("--age-ms", "-1"), ("--burst", str(2**32))):
        bad = subprocess.run([*cli, *option], capture_output=True, text=True)
        assert bad.returncode == 1 and "nixith-verified:" in bad.stderr
    print("PASS restart CLI and invalid inputs")


interfaces()
installer()
with tempfile.TemporaryDirectory() as tmp:
    runtime(Path(tmp).resolve())
