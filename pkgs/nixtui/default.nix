{ lib, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "nixtui";
  version = (lib.importTOML ./Cargo.toml).package.version;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  meta = {
    description = "Terminal dashboard for managing NixithOS";
    mainProgram = "nixtui";
    platforms = lib.platforms.linux;
  };
}
