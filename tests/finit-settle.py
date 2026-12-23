"""Model Finit's process group cleanup using only private, short-lived tasks."""
import ctypes
import os
from pathlib import Path
import runpy
import shutil
import signal
import subprocess
import sys
import tempfile
from types import SimpleNamespace


def run_batch(emit, root):
    root.mkdir()
    atoms = {
        f"probe-{i}": {
            "d": {"type": "oneshot", "command": "false" if i % 2 else "true"},
            "hard": set(), "deps": set(), "waits": set(),
        }
        for i in range(64)
    }
    settings = SimpleNamespace(
        out=str(root), final_out=str(root), bash=shutil.which("bash"),
        runtime="true", catchall_log=str(root / "output"),
    )
    emit(settings, SimpleNamespace(edge_strength={}), SimpleNamespace(atoms=atoms), atoms)
    (root / "cond/usr").mkdir(parents=True)
    (root / "cond/reconf").touch()
    for path in (root / "finit").iterdir():
        script = path.read_text().replace("/run/units/.finit-rc", str(root / "rc"))
        path.write_text(script.replace("/run/finit/cond", str(root / "cond")))

    names = dict(row.split("\t") for row in (root / "finit-names.tsv").read_text().splitlines())
    for i, atom in enumerate(atoms):
        name = names[atom]
        task = subprocess.Popen([root / "finit" / ("run-" + name)], start_new_session=True)
        status = task.wait()
        # service_monitor() cleans up the task's group before publishing
        # its outcome. Only the waiter in a new session may survive.
        try:
            os.killpg(task.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        assert status == i % 2
        assert (root / "rc" / name).read_text().strip() == str(status)
        result = root / "cond/task" / name
        result.mkdir(parents=True)
        (result / ("failure" if status else "success")).touch()


def main():
    emit = runpy.run_path(sys.argv[1])["emit_finit"]
    # Reap the detached waiters ourselves, including those from failed tasks.
    assert ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) == 0  # PR_SET_CHILD_SUBREAPER
    with tempfile.TemporaryDirectory() as work:
        roots = [Path(work) / str(i) for i in range(4)]
        workers = []
        for root in roots:
            pid = os.fork()
            if pid == 0:
                try:
                    run_batch(emit, root)
                except BaseException:
                    import traceback
                    traceback.print_exc()
                    os._exit(1)
                os._exit(0)
            workers.append(pid)
        for pid in workers:
            assert os.waitpid(pid, 0)[1] == 0
        while True:
            try:
                os.wait()
            except ChildProcessError:
                break
        missing = []
        for root in roots:
            for row in (root / "finit-names.tsv").read_text().splitlines():
                _, name = row.split("\t")
                marker = root / "cond/usr" / ("s" + name[2:14])
                if not marker.exists() or not marker.samefile(root / "cond/reconf"):
                    missing.append(name)
        assert not missing, f"{len(missing)} missing completion markers: {missing[:5]}"
        print("PASS 256 Finit tasks including 128 failures")


if __name__ == "__main__":
    main()
