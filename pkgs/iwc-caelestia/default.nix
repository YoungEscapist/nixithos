# GPL-3.0-only patches to the upstream IWC and Caelestia sources.
{ pkgs, lib, compositor }:
let
  iwc = compositor;
  base = pkgs.caelestia-shell.override { hyprland = pkgs.emptyDirectory; };
  recorder = pkgs.writeShellScriptBin "iwc-record" ''
    export PATH=${lib.makeBinPath (with pkgs; [ wf-recorder ffmpeg pulseaudio slurp wl-clipboard libnotify ])}:"$PATH"
    exec ${pkgs.python3}/bin/python3 -u ${./winter/recorder.py} "$@"
  '';
  desktop = pkgs.writeShellScriptBin "caelestia-desktop" ''
    case "''${1:-settings}" in
      status) exec ${shell}/bin/caelestia-shell ipc call desktop status ;;
      *) exec ${shell}/bin/caelestia-shell ipc call desktop action "''${1:-settings}" ;;
    esac
  '';
  shell = assert base.version == "2.5.0"; base.overrideAttrs (old: {
    pname = "caelestia-iwc";
    src = pkgs.fetchFromGitHub {
      owner = "caelestia-dots";
      repo = "shell";
      rev = "d999d4878ee4cec134168e60d913714566a8cfa6";
      hash = "sha256-PVYroXR/tuQdsWjp2XAqOhgY6dV2kN5nyzH4zha6ZPs=";
    };
    patches = (old.patches or [ ]) ++ [ ./caelestia.patch ./winter.patch ];
    postPatch = (old.postPatch or "") + ''
      mkdir -p modules/winter
      cp ${./winter}/{Desktop,Widgets,Snow,Spring,Minimap}.qml modules/winter/
      cp ${./winter/DesktopButton.qml} modules/utilities/DesktopButton.qml
      cp ${./winter/Recorder.qml} services/Recorder.qml
      cp ${../../branding/nixithos-symbolic.svg} assets/nixithos-symbolic.svg
    '';
  });
  bridge = pkgs.writeScriptBin "iwc-caelestia" ''
    #!${pkgs.python3}/bin/python3
    ${builtins.readFile ./bridge.py}
  '';
  start = pkgs.writeShellScript "iwc-desktop-start" ''
    ${pkgs.dbus}/bin/dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE
    ${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${lib.getExe pkgs.cliphist} store &
    if [ -x /run/current-system/sw/bin/nixith-welcome ]; then
      ${lib.getExe pkgs.foot} --title="NixithOS Live" nixith-welcome &
    fi
    exec ${shell}/bin/caelestia-shell
  '';
  session = pkgs.writeShellScriptBin "iwc-caelestia-session" ''
    export XDG_CURRENT_DESKTOP=IWC XDG_SESSION_TYPE=wayland XDG_SESSION_DESKTOP=IWC
    mkdir -p "$HOME/.config/caelestia"
    export PATH=${lib.makeBinPath [ bridge iwc shell recorder desktop ]}:"$PATH"
    if [ ! -e "''${XDG_CONFIG_HOME:-$HOME/.config}/iwc/config.lua" ]; then
      export IWC_CONFIG=${./config.lua}
    fi
    if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
      exec ${pkgs.dbus}/bin/dbus-run-session -- ${iwc}/bin/iwc -s ${start}
    fi
    exec ${iwc}/bin/iwc -s ${start}
  '';
  entry = pkgs.writeTextDir "share/wayland-sessions/iwc-caelestia.desktop" ''
    [Desktop Entry]
    Name=IWC + Caelestia
    Exec=${session}/bin/iwc-caelestia-session
    Type=Application
    DesktopNames=IWC
  '';
in {
  inherit shell;
  packages = [ session bridge iwc shell recorder desktop pkgs.caelestia-cli pkgs.cliphist pkgs.libnotify
    pkgs.adwaita-icon-theme pkgs.bibata-cursors pkgs.pavucontrol pkgs.networkmanager ];
  desktop = entry.overrideAttrs (_: { passthru.providedSessions = [ "iwc-caelestia" ]; });
}
