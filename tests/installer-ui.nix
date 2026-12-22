# Drive the packaged installer through a complete encrypted dry run in a PTY.
{ pkgs, installer }:
pkgs.runCommand "nixith-installer-ui" {
  inherit (installer) NIXITH_VERSIONS_STABLE NIXITH_VERSIONS_UNSTABLE;
  nativeBuildInputs = [ pkgs.python3 ];
} ''
  python3 ${./installer-ui.py} ${installer}/bin/nixith-installer
  bash ${./installer-profiles.sh} ${installer}
  touch "$out"
''
