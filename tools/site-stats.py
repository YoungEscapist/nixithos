"""Public aggregate counters. No history commits or external dependencies."""
import argparse
import base64
import datetime
import gzip
import json
import os
from pathlib import Path
import time
import urllib.error
import urllib.request

REPO = "YoungEscapist/nixithos"
TAG = "site-stats"
FILES = ["views.gif", "visits.gif", "gui.gif", "console.gif", "daily.gif"]
PIXEL = base64.b64decode("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")
HEADER = ("Internal counters for nixithos.org. This is not an OS build. "
          "Downloading these GIF files changes the approximate counts.\n\n"
          "GitHub Pages publishes the aggregate snapshots for the dashboard.")
MARKER = "<!-- nixithos-stats-v1:"


def api(path, method="GET", body=None, *, media="application/json", missing=False):
    host = "uploads.github.com" if media != "application/json" else "api.github.com"
    data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
    suffix = "/" + path if path else ""
    request = urllib.request.Request(
        f"https://{host}/repos/{REPO}/releases{suffix}", method=method, data=data,
        headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"],
                 "Accept": "application/vnd.github+json", "Content-Type": media,
                 "User-Agent": "nixithos-site-stats"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read() or b"null")
    except urllib.error.HTTPError as error:
        if missing and error.code == 404:
            return None
        raise


def pack(history):
    # Use deltas so low-traffic days cost very little space.
    last = [0] * 6
    deltas = []
    for row in history:
        deltas.append([a - b for a, b in zip(row, last)])
        last = row
    raw = json.dumps(deltas, separators=(",", ":")).encode()
    return HEADER + "\n\n" + MARKER + base64.b64encode(gzip.compress(raw, mtime=0)).decode() + " -->"


def unpack(body):
    if MARKER not in body or not body.endswith(" -->"):
        raise ValueError("Unmanaged release or damaged history. Refusing to modify it.")
    raw = gzip.decompress(base64.b64decode(body.split(MARKER)[1][:-4], validate=True))
    rows = []
    last = [0] * 6
    for changes in json.loads(raw):
        if len(changes) != 6 or any(type(n) is not int or n < 0 for n in changes):
            raise ValueError("Invalid snapshot")
        last = [a + b for a, b in zip(last, changes)]
        rows.append(last)
    return rows


def sample(now):
    rel = api("tags/" + TAG, missing=True)
    if rel is None:
        rel = api("", "POST", {"tag_name": TAG, "target_commitish": "main",
                  "name": "Website traffic counters", "body": pack([]),
                  "prerelease": True, "make_latest": "false"})
    if rel["tag_name"] != TAG or not rel["prerelease"] or rel.get("immutable"):
        raise ValueError("Expected the dedicated, mutable site-stats prerelease")
    history = unpack(rel["body"])
    rid = str(rel["id"])
    assets = {a["name"]: a for a in rel["assets"]}
    for name in FILES:
        if name not in assets:
            if history:
                raise ValueError(f"{name} missing; refusing to reset a running counter")
            assets[name] = api(f"{rid}/assets?name={name}", "POST", PIXEL, media="image/gif")
        if assets[name]["state"] != "uploaded":
            raise ValueError(f"{name} not ready")
    row = [now] + [assets[name]["download_count"] for name in FILES]
    if history:
        if any(a < b for a, b in zip(row, history[-1])):
            raise ValueError("Clock or cumulative counter moved backwards")
        if history[-1][0] == now:
            history.pop()
    # Publish fresh counts right away. During idle periods batch the zeroes.
    publish = (len(history) < 2 or row[1:] != history[-1][1:]
               or now // 900 != history[-1][0] // 900)
    history.append(row)
    body = pack(history)
    # Archive complete blocks BEFORE pruning the live JSON. Never delete an archive.
    while len(body) > 60000 or history[-1][0] - history[0][0] > 90 * 86400:
        cut = max(1, len(history) // 5)
        archive = history[:cut + 1]
        name = f"stats-{archive[0][0]}-{archive[-1][0]}.json"
        data = json.dumps({"columns": ["unix", *FILES], "snapshots": archive},
                          separators=(",", ":")).encode()
        if name not in assets:
            assets[name] = api(f"{rid}/assets?name={name}", "POST", data,
                               media="application/octet-stream")
        if assets[name]["state"] != "uploaded" or assets[name]["size"] != len(data):
            raise ValueError("Could not verify history archive")
        history = history[cut:]
        body = pack(history)
    api(rid, "PATCH", {"body": body, "make_latest": "false"})
    if os.getenv("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            print(f"publish={str(publish).lower()}", file=output)
    print(f"Recorded {len(history)} aggregate snapshots, last at {datetime.datetime.fromtimestamp(now, datetime.timezone.utc)}")


def export_history():
    # Only export validated numbers. The token and release metadata stay in CI.
    rel = api("tags/" + TAG, missing=True)
    history = unpack(rel["body"]) if rel else []
    target = Path("site/stats/stats.json")
    target.write_text(json.dumps(history, separators=(",", ":")), encoding="utf-8")
    print(f"Exported {len(history)} aggregate snapshots")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--export", action="store_true", help="Export saved snapshots for Pages")
    if parser.parse_args().export:
        export_history()
    else:
        sample(int(time.time()))
