{ nixpkgs }:
let
  pkgs = import nixpkgs { };
  stdenv = pkgs.stdenv;
  minimal = stdenv.stage0.isMinimalBootstrap or false;
  hex0 = stdenv.stage0.minimal-bootstrap.stage0-posix.hex0;
  compiler = stdenv.cc.cc;
in
{
  report = {
    inherit minimal;
    platform = stdenv.hostPlatform.system;
    environment = stdenv.name;
    compiler = compiler.name;
    compilerDerivation = compiler.drvPath;
    seed = if minimal then {
      name = hex0.hex0-seed.name;
      derivation = hex0.hex0-seed.drvPath;
      assemblerDerivation = hex0.drvPath;
      sourcesDerivation = pkgs.minimal-bootstrap-sources.drvPath;
      expectedHash = hex0.outputHash;
    } else null;
  };
  inherit compiler;
  seedCheck = if minimal then hex0 else throw "nixith: this Nixpkgs platform does not use a minimal source bootstrap";
  seedInputs =
    if minimal then [ pkgs.minimal-bootstrap-sources hex0.hex0-seed ] else [ ];
}
