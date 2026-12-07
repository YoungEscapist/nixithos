{
  lib,
  stdenv,
  rustPlatform,
  makeWrapper,
  bash,
  coreutils,
  util-linux,
  parted,
  dosfstools,
  e2fsprogs,
  btrfs-progs,
  cryptsetup,
  gnused,
  gnugrep,
  less,
  libxcrypt,
  linuxPackages,
  linuxPackages_latest,
  linuxPackages_6_12,
  linuxPackages_6_6,
  linuxPackages_zen ? null,
  linuxPackages_xanmod_latest ? null,
  unstablePkgs ? import (import ../../lib/pin.nix ../../lib/nixpkgs-unstable.json) {
    inherit (stdenv.hostPlatform) system;
    config = { };
    overlays = [ ];
  },
}:

let
  kernelNames = [
    "linuxPackages"
    "linuxPackages_latest"
    "linuxPackages_6_12"
    "linuxPackages_6_6"
    "linuxPackages_zen"
    "linuxPackages_xanmod_latest"
  ];
  versions = packages: lib.concatMapStringsSep "|" (name:
    let version = builtins.tryEval ((packages.${name}.kernel.version or "") + "");
    in if version.success then version.value else ""
  ) kernelNames;
  path = lib.makeBinPath [
    bash
    coreutils
    util-linux
    parted
    dosfstools
    e2fsprogs
    btrfs-progs
    cryptsetup
    gnused
    gnugrep
    less
  ];
in
rustPlatform.buildRustPackage {
  pname = "nixith-installer";
  version = (lib.importTOML ./Cargo.toml).package.version;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ libxcrypt ];

  preBuild = ''
    export NIXITH_INSTALL_SH="$out/libexec/nixith-installer/install.sh"
    export NIXITH_PINS="$out/share/nixith-installer/pins"
    export NIXITH_SCREENSHOTS="$out/share/nixith-installer/screenshots"
  '';

  env = {
    NIXITH_STABLE = "${lib.trivial.release} ${lib.trivial.codeName}";
    NIXITH_UNSTABLE = "nixos-unstable · ${unstablePkgs.lib.trivial.release} ${unstablePkgs.lib.trivial.codeName}";
    NIXITH_KERNELS_STABLE = versions {
      inherit linuxPackages linuxPackages_latest linuxPackages_6_12 linuxPackages_6_6 linuxPackages_zen linuxPackages_xanmod_latest;
    };
    NIXITH_KERNELS_UNSTABLE = versions unstablePkgs;
  };

  postInstall = ''
    install -Dm755 ${./install.sh} "$out/libexec/nixith-installer/install.sh"
    patchShebangs "$out/libexec"
    install -Dm644 ${../../lib/nixpkgs.json} "$out/share/nixith-installer/pins/nixpkgs.json"
    install -Dm644 ${../../lib/nixpkgs-unstable.json} "$out/share/nixith-installer/pins/nixpkgs-unstable.json"
    mkdir -p "$out/share/nixith-installer/screenshots"
    for screenshot in ${../../branding/screenshots}/*.png; do
      case "''${screenshot##*/}" in
        dwl.png|parallax.png) continue ;;
      esac
      cp "$screenshot" "$out/share/nixith-installer/screenshots/"
    done
    wrapProgram "$out/bin/nixith-installer" \
      --prefix PATH : ${path} \
      --suffix PATH : /run/wrappers/bin:/run/current-system/sw/bin
    makeWrapper "$out/bin/nixith-installer" "$out/bin/nixith-net" --add-flags --net
  '';

  meta = {
    description = "NixithOS console installer and network setup";
    license = lib.licenses.mit;
    mainProgram = "nixith-installer";
    platforms = lib.platforms.linux;
  };
}
