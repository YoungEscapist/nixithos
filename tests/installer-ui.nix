# Drive the packaged installer through a complete encrypted dry run in a PTY.
{ pkgs, installer }:
pkgs.runCommand "nixith-installer-ui" {
  nativeBuildInputs = [ pkgs.python3 ];
} ''
  python3 ${./installer-ui.py} ${installer}/bin/nixith-installer
  bash ${./installer-profiles.sh} ${installer}
  touch "$out"
''
