# The loadable command must agree with the installed client at every step,
# including after supervise exits and leaves a stale status file.
{ nixpkgs, system }:
let
  pkgs = import nixpkgs {
    inherit system;
    overlays = [ (import ../pkgs/overlay.nix) ];
  };
  status = pkgs.callPackage ../pkgs/systemd-shim/s6-status.nix { };
in
pkgs.runCommand "nixith-s6-status-check" { nativeBuildInputs = [ pkgs.s6 ]; } ''
  set -eu
  enable -f "${status}/lib/s6-status.so" nixith_svstat
  mkdir -p svc/event
  touch svc/down
  echo 3 > svc/notification-fd
  cat > svc/run <<'RUN'
  #!${pkgs.runtimeShell}
  while ! test -f notify; do sleep 0.02; done
  echo >&3
  exec sleep 60
  RUN
  chmod +x svc/run
  check() {
    local up=unknown ready=unknown s6_pid=
    builtin nixith_svstat svc
    test "$up $ready" = "$1"
    test "$up $ready" = "$(s6-svstat -o up,ready svc)"
    builtin nixith_svstat svc pid
    test "$s6_pid" = "$(s6-svstat -o pid svc)"
  }
  if builtin nixith_svstat svc; then exit 1; fi
  s6-supervise svc &
  supervisor=$!
  trap 's6-svc -dx svc 2>/dev/null || true' EXIT
  for i in {1..250}; do
    if s6-svstat svc >/dev/null 2>&1; then break; fi
    sleep 0.02
  done
  check "false false"
  s6-svc -u svc
  s6-svwait -u -t 5000 svc
  check "true false"
  touch svc/notify
  s6-svwait -U -t 5000 svc
  check "true true"
  s6-svc -d svc
  s6-svwait -D -t 5000 svc
  check "false false"
  s6-svc -x svc
  wait "$supervisor"
  trap - EXIT
  if builtin nixith_svstat svc; then exit 1; fi
  touch "$out"
''
