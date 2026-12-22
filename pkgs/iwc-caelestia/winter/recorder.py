"""One Caelestia capture. Commands on stdin are pause (toggle) and stop."""
import argparse
import json
import os
from pathlib import Path
import re
import select
import shutil
import signal
import subprocess as sp
import sys
import tempfile
import time

def notify(title, text):
    try:
        sp.run(["notify-send", "-a", "Caelestia", title, str(text)], timeout=2, check=False)
    except (OSError, sp.TimeoutExpired):
        pass

def capture_args(args):
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    display = os.environ["WAYLAND_DISPLAY"].replace("/", "_")
    outputs = json.loads((runtime / f"iwc-{display}.json").read_text())["monitors"]
    cmd = ["wf-recorder", "--no-dmabuf", "-D", "-r", "60", "-x", "yuv420p"]
    if args.region:
        geometry = args.region
        if geometry == "slurp":
            result = sp.run(["slurp", "-f", "%x,%y %wx%h"], stdin=sp.DEVNULL, stdout=sp.PIPE, text=True)
            if result.returncode:
                raise SystemExit(0)
            geometry = result.stdout.strip()
        m = re.fullmatch(r"(-?\d+),(-?\d+) (\d+)x(\d+)", geometry)
        if not m:
            raise ValueError("Неверная область записи")
        x, y, w, h = map(int, m.groups())
        w, h = w & ~1, h & ~1
        monitor = next((o for o in outputs if o["x"] <= x and o["y"] <= y
                        and x+w <= o["x"]+o["width"] and y+h <= o["y"]+o["height"]), None)
        if not monitor or min(w, h) < 2:
            raise ValueError("Выберите область внутри одного экрана")
        cmd += ["-g", f"{x},{y} {w}x{h}"]
    else:
        monitor = next((o for o in outputs if o["focused"]), outputs[0])
    cmd += ["-o", monitor["name"]]
    if args.sound:
        sink = sp.check_output(["pactl", "get-default-sink"], text=True, timeout=4).strip()
        if not sink:
            raise RuntimeError("Не найдено устройство вывода звука")
        cmd += ["--audio-backend=pulse", "--audio=" + sink + ".monitor", "-C", "aac"]
    return cmd

def finish(proc):
    if proc.poll() is None:
        proc.send_signal(signal.SIGINT)
        try:
            proc.wait(timeout=10)
        except sp.TimeoutExpired:
            proc.kill()
            proc.wait()
            raise RuntimeError("Рекордер не завершил запись за 10 секунд")

def capture(cmd, work):
    # Close each segment before pausing. The final remux skips time on pause.
    segments = []
    encoding = ["-c", "h264_nvenc", "-p", "preset=p4", "-p", "cq=20", "-p", "b=0"]
    software = ["-c", "libx264", "-p", "preset=veryfast", "-p", "crf=20"]
    if "-g" in cmd:
        w, h = map(int, cmd[cmd.index("-g") + 1].split()[1].split("x"))
        if w < 160 or h < 128:
            encoding = software
    proc = None
    data = b""
    try:
        while True:
            if proc is None:
                part = work / f"{len(segments):05d}.mkv"
                with (work / "capture.log").open("ab") as log:
                    proc = sp.Popen(cmd + encoding + ["-f", str(part)], stdin=sp.DEVNULL,
                                    stdout=log, stderr=log)
                # NVENC can fail asynchronously during the first frame.
                deadline = time.monotonic() + 2
                while proc.poll() is None and not part.exists() and time.monotonic() < deadline:
                    time.sleep(0.05)
                if proc.poll() is not None:
                    if not segments and "h264_nvenc" in encoding:
                        encoding = software
                        part.unlink(missing_ok=True)
                        proc = None
                        continue
                    raise RuntimeError("Ошибка запуска wf-recorder")
                print("recording", flush=True)
            while b"\n" not in data:
                if proc.poll() is not None:
                    raise RuntimeError("Запись неожиданно прервалась")
                if select.select([0], [], [], 0.3)[0]:
                    data += os.read(0, 1024) or b"stop\n"
            action, data = data.split(b"\n", 1)
            finish(proc)
            proc = None
            if part.exists() and part.stat().st_size > 0:
                segments.append(part)
            if action != b"pause":
                break
            print("paused", flush=True)
            while b"\n" not in data:
                data += os.read(0, 1024) or b"stop\n"
            action, data = data.split(b"\n", 1)
            if action != b"pause":
                break
    finally:
        if proc is not None:
            finish(proc)
    if not segments:
        raise RuntimeError("Нет записанных кадров")
    return segments, action == b'copy'

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("-r", "--region", nargs="?", const="slurp")
    parser.add_argument("-s", "--sound", action="store_true")
    args = parser.parse_args()
    cmd = capture_args(args)
    videos = Path(os.environ.get("XDG_VIDEOS_DIR") or Path.home() / "Videos")
    dest = Path(os.environ.get("CAELESTIA_RECORDINGS_DIR") or videos / "Recordings")
    dest.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=".capture-", dir=dest))
    try:
        segments, copy = capture(cmd, work)
        print("saving", flush=True)
        (work / "parts.txt").write_text("".join(f"file '{p.name}'\n" for p in segments))
        with (work / "capture.log").open("ab") as log:
            sp.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "concat", "-i", "parts.txt",
                    "-map", "0:v:0", *(["-map", "0:a:0"] if args.sound else []),
                    "-c", "copy", "-movflags", "+faststart", "final.mp4"],
                   cwd=work, stdout=log, stderr=log, check=True)
        stem = time.strftime("recording_%Y%m%d_%H-%M-%S")
        for idx in range(1000):
            path = dest / (stem + (f"_{idx}" if idx else "") + ".mp4")
            try:
                os.link(work / "final.mp4", path)
                break
            except FileExistsError:
                continue
        else:
            raise RuntimeError("Не удалось выбрать имя файла")
    except Exception as exc:
        raise RuntimeError(f"{exc}. Фрагменты и журнал в {work}") from exc
    shutil.rmtree(work)
    if copy:
        sp.run(["wl-copy", "--type", "text/uri-list"], input=(path.as_uri() + "\n").encode(), stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    notify("Запись сохранена", path)

if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except Exception as exc:
        print(exc, file=sys.stderr)
        notify("Не удалось записать экран", exc)
        sys.exit(1)
