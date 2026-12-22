{ pkgs, lib, stdenv, pkg-config, wlroots_0_20, wayland, libxkbcommon, libinput, lua5_4 }:

let
  inherit (import ../nixith-verified/toolchain.nix { inherit pkgs; }) compiler source;
  std = pkgs.runCommand "rattle-compositor-std" { } ''
    mkdir -p "$out"
    cd ${source}/rattle
    source bootstrap/steps.sh
    compile ${compiler} "$out" library/std
  '';
  dwrVersion = "0.9.0";
  buildCompositor = pname: version: description:
    let
      iwc = pname == "iwc";
    in
    stdenv.mkDerivation {
      inherit pname version;
      src = ./dwr;
      patches = lib.optional iwc ./iwc.patch;
      postPatch = lib.optionalString iwc ''
        cp ${./iwc}/* .
      '';
      nativeBuildInputs = [ pkg-config ];
      buildInputs = [ wlroots_0_20 wayland libxkbcommon libinput ] ++ lib.optionals iwc [ lua5_4 pkgs.pixman pkgs.libdrm ];
      # Rattle stores additional data after the ELF image.
      dontStrip = true;
      dontPatchELF = true;
      buildPhase = ''
        runHook preBuild
        export RATTLE=${compiler} RATTLE_STD=${std}
        bash ${./build.sh} ${pname}
        runHook postBuild
      '';
      doInstallCheck = iwc;
      nativeInstallCheckInputs = lib.optionals iwc [ pkgs.foot pkgs.python3 ];
      installCheckPhase = lib.optionalString iwc ''
        export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; }}
        timeout 60 python3 ${./check-iwc.py} "$out/bin/iwc" "$out/bin/iwcctl" \
          ${../iwc-caelestia/bridge.py} ${../iwc-caelestia/config.lua}
      '';
      doCheck = !iwc;
      nativeCheckInputs = lib.optionals (!iwc) [ pkgs.foot ];
      checkPhase = ''
        export XDG_RUNTIME_DIR=$(mktemp -d)
        export HOME="$XDG_RUNTIME_DIR"
        export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; }}
        timeout 40 ./checks
      '';
      installPhase = ''
        runHook preInstall
        install -Dm755 main "$out/bin/${pname}"
        cat > "$out/bin/${pname}ctl" <<EOF_CTL
        #!${stdenv.shell}
        exec "$out/bin/${pname}" --control "\$@"
        EOF_CTL
        chmod +x "$out/bin/${pname}ctl"
        ${if iwc then ''
          install -Dm644 config.lua "$out/share/iwc/config.lua"
        '' else ''
          ln -s dwr "$out/bin/dwr-rattle"
        ''}
        runHook postInstall
      '';
      meta = {
        inherit description;
        mainProgram = pname;
        platforms = [ "x86_64-linux" ];
        license = lib.licenses.gpl3Only;
      };
    };
in
{
  dwr = buildCompositor "dwr" dwrVersion "DWR Rattle tiling Wayland compositor";
  iwc = buildCompositor "iwc" "0.4.0" "DWR Rattle with Lua configuration and an infinite floating canvas";
}
