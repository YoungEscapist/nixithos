# The installed system is configured by the installer, independently of this live session.
{ config, lib, pkgs, ... }:
let
  welcome = pkgs.writeShellScriptBin "nixith-welcome" ''
    printf '\033[1;36m\n   NixithOS    /    LIVE DESKTOP\033[0m\n\n'
    printf '   IWC + Caelestia      26.11 stable  /  27.05 unstable\n\n'
    printf '   Enter           Open the installer\n'
    printf '   Space + Enter   Explore the live desktop\n\n'
    printf '   Super + Enter   Terminal\n   Super + Space   Applications\n   Super + A       Dashboard\n\n'
    printf '   To install later, run sudo nixith-installer in a terminal.\n\n   > '
    IFS= read -r answer || exit
    if [ -z "$answer" ]; then exec sudo nixith-installer; fi
  '';
in {
  imports = [ ./iso.nix ];
  image.baseName = lib.mkOverride 40 "nixithos-graphical-${config.system.nixos.release}-${pkgs.stdenv.hostPlatform.system}";
  isoImage.volumeID = lib.mkOverride 40 "nixithos-gui-${config.system.nixos.release}-x86_64";
  nixithos.liveInstaller = false;
  fonts.fontconfig.enable = true;
  xdg.icons.enable = true;
  xdg.mime.enable = true;
  nixithos.desktop.iwc-caelestia.enable = true;
  nixithos.desktop.displayManager = "none";
  networking.networkmanager.enable = lib.mkForce true;
  networking.wireless.enable = lib.mkForce false;
  environment.systemPackages = [
    welcome
    (pkgs.makeDesktopItem {
      name = "nixith-install";
      desktopName = "Install NixithOS";
      exec = "foot sudo nixith-installer";
      icon = "system-software-install";
      categories = [ "System" ];
    })
  ];
  environment.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ] && [ "$(id -un)" = nixith ] && [ -z "''${WAYLAND_DISPLAY:-}" ]; then
      if [ ! -e "$HOME/.live-desktop-started" ]; then
        touch "$HOME/.live-desktop-started"
        export WLR_RENDERER_ALLOW_SOFTWARE=1
        iwc-caelestia-session || echo "Desktop unavailable. Run sudo nixith-installer here or on tty2."
      fi
    fi
  '';
}
