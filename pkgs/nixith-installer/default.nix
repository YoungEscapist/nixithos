{
  lib,
  stdenv,
  rustPlatform,
  makeWrapper,
  buildPackages,
  libsixel,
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
  profiles ? import ../../profiles,
  stablePkgs ? import (import ../../lib/pin.nix ../../lib/nixpkgs.json) {
    inherit (stdenv.hostPlatform) system;
    config = { };
    overlays = [ (import ../overlay.nix) ];
  },
  unstablePkgs ? import (import ../../lib/pin.nix ../../lib/nixpkgs-unstable.json) {
    inherit (stdenv.hostPlatform) system;
    config = { };
    overlays = [ (import ../overlay.nix) ];
  },
}:

let
  muslPayload = import ../../musl/installer.nix { inherit (stdenv.hostPlatform) system; };
  names = builtins.attrNames profiles;
  # A custom ISO may replace a built-in module under the same name.
  standard = import ../../profiles;
  builtinsInUse = lib.filter (name: profiles.${name} == (standard.${name} or null)) names;
  # Custom profiles with the same name must keep the usual single-step UI.
  securityGroups = lib.optionalAttrs (lib.elem "cybersecurity" builtinsInUse)
    (import ../../profiles/cybersecurity/catalog.nix);
  validName = name: builtins.match "[a-z][a-z0-9_-]{0,47}" name != null;
  installProfile = name: path: ''
    dest="$out/libexec/nixith-installer/profiles/${name}"
    mkdir -p "$dest"
    if test -d ${path}; then
      cp -r ${path}/. "$dest/"
    else
      install -m644 ${path} "$dest/default.nix"
    fi
    test -f "$dest/default.nix"
    if [[ -n $(find "$dest" -type l -print -quit) ]]; then
      echo "Profile ${name} contains a symlink" >&2
      exit 1
    fi
  '';
  kernelNames = [
    "linuxPackages"
    "linuxPackages_latest"
    "linuxPackages_7_4"
    "linuxPackages_6_12"
    "linuxPackages_6_6"
    "linuxPackages_zen"
    "linuxPackages_xanmod_latest"
  ];
  # Key by the IDs written to configuration.nix, independent of menu order.
  versions = packages:
    let
      compositors = packages.callPackage ../nixith-compositors { };
      caelestia = import ../iwc-caelestia {
        pkgs = packages;
        inherit lib;
        compositor = compositors.iwc;
      };
      kernelVersion = name:
        let
          version = builtins.tryEval ((packages.${name}.kernel.version or "") + "");
          # Retire the separate entry once the channel catches up.
          redundant = name == "linuxPackages_7_4"
            && lib.versionAtLeast packages.linuxPackages_latest.kernel.version "7.4";
        in if redundant || !version.success then "" else version.value;
    in builtins.toJSON (lib.genAttrs kernelNames kernelVersion // {
      iwc = compositors.iwc.version;
      caelestia = caelestia.shell.version;
      gnome = packages.gnome-shell.version;
      plasma = packages.kdePackages.plasma-workspace.version;
      hyprland = packages.hyprland.version;
      niri = packages.niri.version;
      dwr = compositors.dwr.version;
    });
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
assert lib.assertMsg (builtins.all validName names)
  "Use lowercase profile names with digits, underscores or hyphens (1–48 chars, letter first).";
rustPlatform.buildRustPackage {
  pname = "nixith-installer";
  version = (lib.importTOML ./Cargo.toml).package.version;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ./framebuffer.c ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ libxcrypt ];

  preBuild = ''
    export NIXITH_INSTALL_SH="$out/libexec/nixith-installer/install.sh"
    export NIXITH_PINS="$out/share/nixith-installer/pins"
    $CC -std=c11 -O2 -Wall -Wextra -Werror framebuffer.c -o framebuffer
    export NIXITH_FRAMEBUFFER="$out/libexec/nixith-installer/framebuffer"
    export NIXITH_SCREENSHOTS="$out/share/nixith-installer/screenshots"
  '';

  env = {
    NIXITH_SIXEL = "${lib.getExe' libsixel "img2sixel"}";
    NIXITH_PROFILES = lib.concatStringsSep "|" names;
    NIXITH_BUILTIN_PROFILES = lib.concatStringsSep "|" builtinsInUse;
    NIXITH_SECURITY_GROUPS = builtins.toJSON securityGroups;
    NIXITH_STABLE = "${stablePkgs.lib.trivial.release} ${stablePkgs.lib.trivial.codeName} (stable)";
    NIXITH_UNSTABLE = "${unstablePkgs.lib.trivial.release} ${unstablePkgs.lib.trivial.codeName} (unstable)";
    NIXITH_VERSIONS_STABLE = versions stablePkgs;
    NIXITH_VERSIONS_UNSTABLE = versions unstablePkgs;
  };

  postInstall = ''
    install -Dm755 ${./install.sh} "$out/libexec/nixith-installer/install.sh"
    ${lib.optionalString (stdenv.hostPlatform.system == "x86_64-linux") ''
      ln -s ${muslPayload} "$out/libexec/nixith-installer/musl"
    ''}
    install -m644 ${./layout.sh} "$out/libexec/nixith-installer/layout.sh"
    install -m644 ${./musl.sh} "$out/libexec/nixith-installer/musl.sh"
    patchShebangs "$out/libexec"
    ${lib.concatStringsSep "\n" (lib.mapAttrsToList installProfile profiles)}
    ${lib.optionalString (securityGroups != { }) ''
      printf '%s\n' ${lib.escapeShellArgs (builtins.attrNames securityGroups)} \
        > "$out/libexec/nixith-installer/security-groups"
    ''}
    install -Dm644 ${../../lib/nixpkgs.json} "$out/share/nixith-installer/pins/nixpkgs.json"
    install -Dm644 ${../../lib/nixpkgs-unstable.json} "$out/share/nixith-installer/pins/nixpkgs-unstable.json"
    install -m755 framebuffer "$out/libexec/nixith-installer/"
    mkdir -p "$out/share/nixith-installer/screenshots"
    ${buildPackages.librsvg}/bin/rsvg-convert -b black -w 512 -h 512 \
      ${../../branding/nixithos-symbolic.svg} -o "$out/share/nixith-installer/screenshots/logo.png"
    # Render the vector marks onto a common canvas. Keep ninit square so
    # the same source can also be used as a standalone icon.
    for source in ${../../branding/init}/*.svg; do
      name=$(basename "$source" .svg)
      args=()
      if [ "$name" = ninit ]; then
        args=(--page-width=1200 --page-height=560 --width=480 --left=360 --top=40)
      fi
      ${buildPackages.librsvg}/bin/rsvg-convert -b black "''${args[@]}" "$source" \
        -o "$out/share/nixith-installer/screenshots/init-$name.png"
    done
    install -Dm644 -t "$out/share/doc/nixith-installer/init" \
      ${../../branding/init}/{README.md,LICENSE-*}
    for screenshot in ${../../branding/screenshots}/*.png; do
      case "''${screenshot##*/}" in
        dwl.png|parallax.png) continue ;;
      esac
      cp "$screenshot" "$out/share/nixith-installer/screenshots/"
    done
    # Include every selectable preview. Catch renamed or missing files at
    # package build time, before the live image is assembled.
    for id in logo dm-sddm-plasma boot-grub-bios $(sed -n 's/^ *preview: "\\([^"]\\+\\)",$/\\1/p' src/choices.rs); do
      test -s "$out/share/nixith-installer/screenshots/$id.png" || {
        echo "Missing installer preview: $id" >&2
        exit 1
      }
    done
    wrapProgram "$out/bin/nixith-installer" \
      --prefix PATH : ${path} \
      --suffix PATH : /run/wrappers/bin:/run/current-system/sw/bin
    makeWrapper "$out/bin/nixith-installer" "$out/bin/nixith-net" --add-flags --net
  '';

  meta = {
    description = "NixithOS console installer and network setup";
    # MIT installer, plus the bundled init artwork.
    license = with lib.licenses; [ mit asl20 bsd2 ];
    mainProgram = "nixith-installer";
    platforms = lib.platforms.linux;
  };
}
