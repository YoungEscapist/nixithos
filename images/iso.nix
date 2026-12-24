# The installation/live image: NixOS's own minimal installation CD, with
# this tree's base modules (s6-rc in place of systemd) and NixithOS's name.
#
#   nix-build -A iso      (result/iso/nixithos-….iso)
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  stablePin = builtins.fromJSON (builtins.readFile ../lib/nixpkgs.json);
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    {
      options.nixithos.installer.profiles = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = import ../profiles;
        description = "Named Nix modules or directories with default.nix to offer in the installer.";
      };
      options.nixithos.liveInstaller = lib.mkEnableOption "the console installer on tty1" // {
        default = true;
      };
    }
  ];

  image.baseName = lib.mkForce "nixithos-${config.system.nixos.release}-${pkgs.stdenv.hostPlatform.system}";
  system.nixos.versionSuffix = lib.mkIf (config.system.nixos.release == stablePin.release)
    ".${builtins.substring 0 12 stablePin.rev}";
  # (the label the boot menu finds the image by: at most 32 characters)
  isoImage.volumeID = lib.mkForce "nixithos-${lib.versions.majorMinor lib.version}-${pkgs.stdenv.hostPlatform.uname.processor}";

  # Stage 1 resolves the label (or findiso) through /dev/root and prefixes
  # paths inside the live root itself when mounting them.
  boot.kernelParams = [ "root=LABEL=${config.isoImage.volumeID}" ];
  fileSystems = lib.mkImageMediaOverride {
    "/iso" = lib.mkImageMediaOverride { device = lib.mkForce "/dev/root"; };
    "/nix/.ro-store" = lib.mkImageMediaOverride {
      device = lib.mkForce "/iso/nix-store.squashfs";
    };
  };

  # The image can also be booted as a file on a disk, by another boot loader:
  # its kernel and initrd with `findiso=/path/to/the.iso` on the command line
  # (stage 1 mounts each file system it finds, looking for that path).  The
  # file systems such a disk is likely to have, then:
  boot.initrd.supportedFilesystems = [
    "btrfs"
    "ext4"
    "exfat"
  ];

  # Use the installed GRUB theme in UEFI mode, including any user
  # override. Keep the background for configurations without a theme.
  # BIOS uses the matching syslinux menu below.
  isoImage.splashImage = "${config.nixithos.branding.artwork}/share/nixithos/splash-bios.png";
  isoImage.efiSplashImage = "${config.nixithos.branding.artwork}/share/nixithos/splash-efi.png";
  isoImage.grubTheme = config.boot.loader.grub.theme;
  isoImage.syslinuxTheme = lib.mkForce ''
    MENU TITLE ${config.system.nixos.distroName}
    MENU RESOLUTION 800 600
    MENU CLEAR
    MENU ROWS 6
    MENU CMDLINEROW -4
    MENU TIMEOUTROW -3
    MENU TABMSGROW  -2
    MENU HELPMSGROW -1
    MENU HELPMSGENDROW -1
    MENU VSHIFT 18
    MENU MARGIN 22
    #                                FG:AARRGGBB  BG:AARRGGBB   shadow
    MENU COLOR BORDER       30;44      #00000000    #00000000   none
    MENU COLOR SCREEN       37;40      #FF000000    #00000000   none
    MENU COLOR TABMSG       37;40      #80FFFFFF    #00000000   none
    MENU COLOR TIMEOUT      1;37;40    #FFFFFFFF    #00000000   none
    MENU COLOR TIMEOUT_MSG  37;40      #FFFFFFFF    #00000000   none
    MENU COLOR CMDMARK      1;37;40    #FFFFFFFF    #00000000   none
    MENU COLOR CMDLINE      37;40      #FFFFFFFF    #00000000   none
    MENU COLOR TITLE        1;37;40    #00000000    #00000000   none
    MENU COLOR UNSEL        37;40      #FFC0C0C0    #00000000   none
    MENU COLOR SEL          7;37;40    #FF000000    #FFFFFFFF   std
  '';

  # The live user is "nixith" (NixOS's image has "nixos"), without a password,
  # logged in on the consoles.
  users.users.nixos.enable = false;
  users.users.nixith = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ];
    initialHashedPassword = "";
  };
  services.getty.autologinUser = lib.mkOverride 45 "nixith";
  nix.settings.trusted-users = lib.mkForce [
    "root"
    "nixith"
  ];
  # (no configuration of the live system itself in /etc/nixith: this one is
  # built from the tree, not changed in place)
  installer.cloneConfig = false;

  # The installer (../pkgs/nixith-installer) starts by itself on tty1, once a
  # boot; quitting it leaves a shell there, and `sudo nixith-installer` starts
  # it again.
  # Put the offline NixithOS handbook at the live image's standard help entry point.
  documentation.nixos.enable = lib.mkForce false;
  system.build.nixithInstaller = pkgs.nixithos.installer.override {
    inherit (config.nixithos.installer) profiles;
  };
  # Use the Rattle restart table on live media only.
  nixithos.verifiedRestart = true;
  nixithos.bootSplash.enable = lib.mkDefault true;
  # Show the same terminal mark on the live console and desktop.
  nixithos.branding.fastfetch.install = lib.mkDefault true;
  # BIOS guests have no EFI framebuffer. Bring virtio graphics up before
  # switch_root so the snowflake covers init on both firmware paths.
  boot.initrd.kernelModules = lib.mkIf config.nixithos.bootSplash.enable [ "virtio_gpu" ];
  environment.systemPackages = [
    config.system.build.nixithInstaller
    pkgs.nixithos.verified
    (pkgs.writeShellScriptBin "nixos-help" ''
      exec nixith manual "$@"
    '')
  ];
  environment.loginShellInit = lib.mkIf config.nixithos.liveInstaller ''
    if [ "$(tty)" = /dev/tty1 ] && [ "$(id -un)" = nixith ] && [ ! -e /run/nixith-installer.started ]; then
      sudo touch /run/nixith-installer.started
      sudo nixith-installer
    fi
  '';

  # Cyrillic, borders, block graphics and the installer check mark.
  console.font = "nixith-8x16";
  console.packages = [ pkgs.nixithos.consoleFont pkgs.terminus_font ];
  console.earlySetup = true;

  # Carry the IWC and DWR closures for installation from the live store.
  isoImage.storeContents = config.nixithos.desktop.imagePackages;

  services.getty.helpLine = lib.mkForce ''
    The "nixith" and "root" accounts have empty passwords.

    To install NixithOS: `sudo nixith-installer`.  To connect to a network:
    `nixith-net` (or `nmtui`). For the offline handbook: `nixith manual`.

    To log in over ssh you must set a password for either "nixith" or "root"
    with `passwd` (prefix with `sudo` for "root"), or add your public key to
    /home/nixith/.ssh/authorized_keys or /root/.ssh/authorized_keys.

    To install by hand: partition and mount the disk on /mnt, then
    `sudo nixith generate-config --root /mnt`, edit
    /mnt/etc/nixith/configuration.nix and `sudo nixith install`.
  '';
}
