"""Exercise the packaged IWC, its control client and the Caelestia bridge."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def wait_for(predicate):
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        if server.poll() is not None:
            raise RuntimeError(f"IWC exited with {server.returncode}")
        if predicate():
            return
        time.sleep(0.03)
    raise RuntimeError(f"Timeout at line {predicate.__code__.co_firstlineno}, last state: {state()}")


def state():
    return status.read_text() if status.exists() else ""


def snapshot():
    return json.loads(report.read_text())


def monitor():
    return snapshot()["monitors"][0]


def control(*args):
    subprocess.run([iwcctl, *args], check=True)


def bridge(*args):
    return subprocess.check_output([sys.executable, bridge_path, *args], text=True)


iwc, iwcctl, bridge_path, session_config = sys.argv[1:]
with tempfile.TemporaryDirectory() as directory:
    runtime = Path(directory)
    config = runtime / "config.lua"
    config.write_text(Path(session_config).read_text())
    os.environ.update(HOME=directory, XDG_RUNTIME_DIR=directory, IWC_CONFIG=str(config),
                      WLR_BACKENDS="headless", WLR_RENDERER="pixman", WLR_HEADLESS_OUTPUTS="1")
    for key in ("WAYLAND_DISPLAY", "DISPLAY", "WAYLAND_SOCKET", "DBUS_SESSION_BUS_ADDRESS"):
        os.environ.pop(key, None)
    display = runtime / "display"
    status = display
    startup = 'echo "$WAYLAND_DISPLAY" > "$XDG_RUNTIME_DIR/display"; exec cat >/dev/null'
    clients = []
    server = subprocess.Popen([iwc, "-s", startup], stdout=subprocess.DEVNULL)
    try:
        wait_for(lambda: display.exists() and display.read_text().strip())
        wayland = os.environ["WAYLAND_DISPLAY"] = display.read_text().strip()
        status = runtime / f"iwc-{wayland}.status"
        report = runtime / f"iwc-{wayland}.json"
        wait_for(lambda: report.exists() and "layout [D]" in state())
        for name in ("first", "second", "third"):
            clients.append(subprocess.Popen(["foot", "-a", name, "-e", "sleep", "60"]))
            wait_for(lambda: f"appid {name}" in state())
        windows = snapshot()["clients"]
        assert len({tuple(w["geometry"]) for w in windows}) == 3
        first = str(next(w["id"] for w in windows if w["appId"] == "first"))
        bridge("control", first, "focus")
        wait_for(lambda: "appid first" in state())
        assert list(json.loads(bridge("cursor")).values()) == snapshot()["cursor"]
        bridge("control", first, "fullscreen")
        wait_for(lambda: "fullscreen 1" in state())
        bridge("control", first, "fullscreen")
        wait_for(lambda: "fullscreen 0" in state())
        control("floating")
        wait_for(lambda: monitor()["canvas"])
        control("zoom-in")
        wait_for(lambda: monitor()["camera"][2] > 1)
        control("pan-right")
        wait_for(lambda: monitor()["camera"][0] > 500)
        camera = monitor()["camera"]
        bridge("workspace", "0", "2")
        wait_for(lambda: monitor()["tags"] == 2)
        assert not monitor()["canvas"] and monitor()["camera"] == [0, 0, 1]
        bridge("workspace", "0", "1")
        wait_for(lambda: monitor()["tags"] == 1)
        assert monitor()["canvas"] and monitor()["camera"] == camera
        control("tiling")
        wait_for(lambda: "layout [D]" in state())
        config.write_text('return {layout="niri", animations=true, animation_duration=120}')
        control("reload")
        wait_for(lambda: "layout |||" in state())
        assert snapshot()["animationDuration"] == 120
        config.write_text('return {layout="master", gaps=-1}')
        control("reload")
        # A later command acts as a barrier for the rejected configuration.
        control("keyboard-layout", "1")
        wait_for(lambda: snapshot()["keyboard"]["active"] == 1)
        assert "layout |||" in state() and snapshot()["animationDuration"] == 120
        config.write_text('return {layout="master"}')
        control("reload")
        wait_for(lambda: "layout []=" in state())
        control("niri")
        wait_for(lambda: "layout |||" in state())
        control("dwindle")
        wait_for(lambda: "layout [D]" in state())
        bridge("control", first, "tag", "3")
        wait_for(lambda: any(str(w["id"]) == first and w["tags"] == 4 for w in snapshot()["clients"]))
        bridge("control", first, "close")
        wait_for(lambda: len(snapshot()["clients"]) == 2)
        for window in snapshot()["clients"]:
            bridge("control", str(window["id"]), "close")
        wait_for(lambda: not snapshot()["clients"])
        control("quit")
        assert server.wait(timeout=5) == 0
        assert not report.exists()
    finally:
        for proc in [*clients, server]:
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=4)
print("PASS IWC layouts, canvas, Lua reload, keyboard and Caelestia controls")
