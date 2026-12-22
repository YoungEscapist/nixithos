pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property int refCount: 0
    property string phase: "idle"
    readonly property bool running: worker.running
    readonly property bool paused: phase === "paused"
    property int elapsed: 0

    function start(extraArgs = []): void {
        if (worker.running) return;
        elapsed = 0;
        phase = "starting";
        worker.exec(["iwc-record", ...extraArgs]);
    }

    function stop(copy = false): void {
        if (worker.running && phase !== "saving") {
            phase = "saving";
            worker.write(copy ? "copy\n" : "stop\n");
        }
    }

    function togglePause(): void {
        if (phase === "recording" || paused)
            worker.write("pause\n");
    }

    Process {
        id: worker
        stdinEnabled: true
        stdout: SplitParser {
            onRead: data => root.phase = data.trim()
        }
        stderr: SplitParser {
            onRead: data => console.warn("iwc-record:", data)
        }
        onExited: {
            root.phase = "idle";
            root.elapsed = 0;
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.phase === "recording"
        onTriggered: root.elapsed++
    }

    IpcHandler {
        target: "recorder"
        function status(): string { return root.phase; }
        function pause(): void { root.togglePause(); }
        function stop(copy: bool): void { root.stop(copy); }
        function toggle(sound: bool, region: string, copy: bool): void {
            if (root.running) {
                root.stop(copy);
                return;
            }
            const args = sound ? ["-s"] : [];
            if (region !== "fullscreen")
                args.push("-r", region);
            root.start(args);
        }
    }
}
