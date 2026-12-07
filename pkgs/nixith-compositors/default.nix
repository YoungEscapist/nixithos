{
  lib,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  wayland-scanner,
  wlroots_0_20,
  wayland,
  wayland-protocols,
  libxkbcommon,
  libinput,
  pixman,
  libdrm,
  libxcb,
  libxcb-wm,
  lua5_4,
}:

let
  buildCompositor =
    {
      pname,
      version,
      rev,
      hash,
      lockFile,
      description,
      extraBuildInputs ? [ ],
      postPatch,
      postInstall ? "",
    }:
    let
      src = fetchFromGitHub {
        owner = "YoungEscapist";
        repo = pname;
        inherit rev hash;
      };
    in
    rustPlatform.buildRustPackage {
      inherit pname version src postPatch postInstall;
      # Evaluate installed configurations using the same dependency pins
      # before the compositor source is fetched or compiled.
      cargoLock.lockFile = lockFile;
      nativeBuildInputs = [ pkg-config wayland-scanner rustPlatform.bindgenHook ];
      buildInputs = [
        wlroots_0_20
        wayland
        wayland-protocols
        libxkbcommon
        libinput
        pixman
        libdrm
        libxcb
        libxcb-wm
      ] ++ extraBuildInputs;
      meta = {
        inherit description;
        mainProgram = pname;
        platforms = lib.platforms.linux;
        license = lib.licenses.gpl3Only;
      };
    };
in
{
  iwc = buildCompositor {
    pname = "iwc";
    version = "0.3.4";
    rev = "2faed4b77a85f48ba87bd8979b21247235aac9e6";
    hash = "sha256-2QjIgo2fTM7bJ6dHjqfS83i8MRmzAMaI0oF/yonvdeY=";
    lockFile = ./iwc.Cargo.lock;
    description = "Rust Wayland compositor with Lua-configured tiling and an infinite floating canvas";
    extraBuildInputs = [ lua5_4 ];
    postPatch = ''
      substituteInPlace src/config.rs \
        --replace-fail '"ghostty"' '"foot"' \
        --replace-fail '"iwc-desktop", "launcher"' '"fuzzel"'
      sed -i \
        -e '/iwc-desktop wallpaper-/d' \
        -e 's/pkill -x okno || cliphist list | okno -dmenu [^|]*/cliphist list | fuzzel --dmenu /' \
        src/config.rs
    '';
    postInstall = ''
      install -Dm755 iwcctl "$out/bin/iwcctl"
      patchShebangs "$out/bin/iwcctl"
      install -Dm644 config.lua "$out/share/iwc/config.lua"
    '';
  };

  dwr = buildCompositor {
    pname = "dwr";
    version = "0.9.0";
    rev = "5f44e4d96ee274bf9fb89d03dcf96659ca7932e2";
    hash = "sha256-LDYAvVXAiL6f6i/LgVGm+VNSYRyG5AenVOUMj2Vwv2g=";
    lockFile = ./dwr.Cargo.lock;
    description = "Lightweight tiling Wayland compositor written in Rust";
    postPatch = ''
      mkdir -p protocols
      cp ${wlroots_0_20.src}/protocol/{wlr-layer-shell-unstable-v1,wlr-output-power-management-unstable-v1}.xml protocols/
      substituteInPlace src/config.rs \
        --replace-fail '"wmenu-run"' '"fuzzel"' \
        --replace-fail 'pub const MODKEY: u32 = WLR_MODIFIER_ALT;' 'pub const MODKEY: u32 = WLR_MODIFIER_LOGO;' \
        --replace-fail 'color(0x222222ff)' 'color(0x000000ff)'
    '';
  };
}
