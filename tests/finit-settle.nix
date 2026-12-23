{ pkgs, compiler ? ../pkgs/unitc/unitc.py }:
pkgs.runCommand "nixith-finit-settle" {
  nativeBuildInputs = [ pkgs.python3 pkgs.util-linux pkgs.bash ];
} ''
  timeout 60 python3 ${./finit-settle.py} ${compiler}
  touch "$out"
''
