"""Route shell actions to the compositor in this Wayland session."""
import json
import os
from pathlib import Path
import socket
import sys
import time

runtime = Path(os.environ["XDG_RUNTIME_DIR"])
stem = "iwc-" + os.environ["WAYLAND_DISPLAY"].replace("/", "_")
mode, *args = sys.argv[1:]


def send(*commands):
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as channel:
        for command in commands:
            channel.sendto(command.encode(), str(runtime / (stem + ".sock")))


if mode == "shortcut" and len(args) == 1:
    os.execlp("caelestia-shell", "caelestia-shell", "ipc", "call", "iwc", "shortcut", args[0])
elif mode == "workspace" and len(args) == 2:
    monitor, tag = map(int, args)
    if monitor >= 0 and 1 <= tag <= 9:
        send(f"monitor {monitor}", f"view {tag}")
elif mode == "control" and len(args) in (2, 3):
    window = int(args[0])
    action = args[1]
    if action in ("close", "focus"):
        send(f"{action} {window}")
    elif action in ("toggle-floating", "fullscreen"):
        send(f"focus {window}", action)
    elif action == "tag" and len(args) == 3 and 1 <= int(args[2]) <= 9:
        send(f"focus {window}", f"tag {int(args[2])}")
elif mode == "cursor":
    send("status")
    time.sleep(0.04)
    data = json.loads((runtime / (stem + ".json")).read_text())
    print(json.dumps(dict(zip(("x", "y"), data["cursor"]))))
else:
    raise SystemExit("Expected shortcut, workspace, control or cursor")
