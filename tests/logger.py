"""Generate system and user service databases for a tiny synthetic unit."""
import subprocess as sp
import tempfile
from pathlib import Path
import sys
import shutil

def generate(base, init, scope, native):
    out = base / "out"
    flags = ["--logger", "/probe/unit-log"] if native else []
    sp.run([sys.executable, Path(__file__).resolve().parents[1] / "pkgs/unitc/unitc.py", "--init", init,
            "--units", base / "in", "--out", out, "--scope", scope,
            "--runtime", "/probe/unit-runtime", "--bash", "/bin/sh",
            "--supervise", "/probe/unit-supervise", *flags], check=True)
    tree = out / {"s6": "source"}.get(init, init)
    data = "\n".join(p.read_text() for p in tree.rglob("*") if p.is_file())
    data = data.replace("'", "").replace('"', "").replace("\0", " ")
    want = "/probe/unit-log" if native and scope == "system" else "/probe/unit-runtime"
    assert want + " log probe" in data, (init, scope, want, data[:700])
    assert "/probe/unit-runtime run " in data
    if want == "/probe/unit-runtime":
        assert "/probe/unit-log" not in data
    if init == "s6" and shutil.which("s6-rc-compile"):
        for sub in ("source", "source-boot"):
            sp.run(["s6-rc-compile", out / ("compiled-" + sub), out / sub], check=True)
    shutil.rmtree(out)
    print(init, scope, native, "OK")

with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    units = base / "in"
    units.mkdir()
    (units / "default.target").write_text("[Unit]\nWants=probe.service\n")
    (units / "probe.service").write_text("[Unit]\nDefaultDependencies=no\n[Service]\nExecStart=/bin/true\n")
    for backend in ("dinit", "runit", "openrc", "finit", "s6", "ninit"):
        for enabled in (False, True):
            generate(base, backend, "system", enabled)
        if backend in ("s6", "dinit"):
            generate(base, backend, "user", True)
