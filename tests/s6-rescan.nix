# Reuse a service name with a new directory, as s6-rc-update does.
# Only this temporary scan tree is supervised. No system services are used.
{ source ? ../., nixpkgs ? import (source + "/lib/nixpkgs.nix") }:
let
  pkgs = import nixpkgs {
    system = builtins.currentSystem;
    overlays = [ (import (source + "/pkgs/overlay.nix")) ];
  };
in pkgs.runCommand "nixith-s6-rescan" { nativeBuildInputs = [ pkgs.s6 ]; } ''
  set -euo pipefail
  # Pre-create event directories. The build sandbox disallows the
  # setgid mode s6 would set when creating them itself.
  mkdir -p scan old/event new/event
  touch old/down new/down
  ln -s "$PWD/old" scan/log
  s6-svscan "$PWD/scan" &
  scanner=$!
  cleanup() {
    s6-svscanctl -t "$PWD/scan" || kill "$scanner" || :
    wait "$scanner" || :
  }
  trap cleanup EXIT
  ready() {
    for i in {1..100}; do
      if s6-svok "$1" 2>/dev/null && test -s "$1/supervise/status"; then return 0; fi
      sleep 0.05
    done
    echo "Missing supervisor for $1" >&2
    return 1
  }
  ready old
  # The old scanner entry still refers to old's inode. Once that
  # supervisor exits it must leave the new directory for the next scan.
  ln -sfn "$PWD/new" scan/log
  s6-svc -x old
  for i in {1..100}; do
    s6-svok old || break
    sleep 0.02
  done
  if s6-svok old; then exit 1; fi
  sleep 1.5
  if test -e new/supervise/status; then
    echo "The old entry started a supervisor in the replacement directory" >&2
    exit 1
  fi
  s6-svscanctl -a "$PWD/scan"
  ready new
  # In-place restarts of the right directory must still work.
  s6-svc -x new
  for i in {1..100}; do
    s6-svok new || break
    sleep 0.02
  done
  ready new
  s6-svscanctl -an "$PWD/scan"
  s6-svok new
  touch "$out"
''
