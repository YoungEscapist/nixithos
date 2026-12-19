{ pkgs ? import <nixpkgs> { } }:
let
  rev = "3237c1496bb7566637d2bacf51c67d8c984d4e56";
  source = pkgs.fetchzip {
    name = "rattle-source";
    url = "https://codeload.github.com/anthropics/rattle/tar.gz/${rev}";
    extension = "tar.gz";
    hash = "sha256-vP0nbrTQ+sGUjBq2HPUCi1hbwbjXNOz4GeM5JCItBHo=";
  };
  archive = pkgs.fetchurl {
    name = "rattle-compiler.tar.gz";
    url = "https://github.com/suryarajendhran/rattle-builds/releases/download/rattle-${builtins.substring 0 9 rev}/rattle-x86_64-unknown-linux-musl.tar.gz";
    hash = "sha256-UJ7XXm5GajpyIIItdd3RGbrFvT/uocpp3YTGILANmFk=";
  };
  compiler = pkgs.runCommand "rattle-compiler" { } ''
    tar -xOzf ${archive} rattle-x86_64-unknown-linux-musl/rattle > "$out"
    echo "f33002fbf311d44a0c1d4df229dbcbed5bdb06e401a992fb12f615fdc35747e0  $out" | sha256sum -c -
    chmod +x "$out"
  '';
in { inherit source compiler; }
