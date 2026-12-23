# Exercise s6-rc-update style replacements without touching system services.
{
  source ? ../.,
  nixpkgs ? import (source + "/lib/nixpkgs.nix"),
  system ? builtins.currentSystem,
}:
let
  pkgs = import nixpkgs {
    inherit system;
    overlays = [ (import (source + "/pkgs/overlay.nix")) ];
  };
in
pkgs.runCommand "nixith-s6-rescan" { } ''
  export S6_BINDIR=${pkgs.s6}/bin
  ${pkgs.python3}/bin/python3 -u ${./s6-rescan.py}
  touch "$out"
''
