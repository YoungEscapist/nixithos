# Mount and swap units for `fileSystems` and `swapDevices`.
#
# systemd creates these at boot, by running a generator over /etc/fstab.
# Here the service database is compiled when the system is built, so the
# same translation is done at evaluation time.  /etc/fstab is still written
# (by nixos/modules/tasks/filesystems.nix), for mount(8) and for people.
{
  config,
  lib,
  utils,
  ...
}:

let
  inherit (utils) escapeSystemdPath fsNeededForBoot;

  networkTypes = [
    "nfs"
    "nfs4"
    "cifs"
    "smb3"
    "ceph"
    "glusterfs"
    "sshfs"
    "fuse.sshfs"
    "9p"
    "davfs"
    "ncpfs"
    "iscsi"
  ];

  # Everything that is not virtual is checked before it is mounted, as
  # systemd-fsck@ would do it.
  noFsck = [
    "auto"
    "tmpfs"
    "ramfs"
    "proc"
    "sysfs"
    "devtmpfs"
    "devpts"
    "overlay"
    "squashfs"
    "erofs"
    "9p"
    "virtiofs"
    "zfs"
    "btrfs"
    "bcachefs"
    "xfs"
    "fuse"
    "none"
  ]
  ++ networkTypes;

  device = fs: if fs.device != null then fs.device else "/dev/disk/by-label/${fs.label}";

  # File systems needed for boot are mounted by the initrd and stay that way.
  mountedLater = lib.filter (fs: !(fsNeededForBoot fs)) config.system.build.fileSystems;

  isAutomount = fs: lib.elem "x-systemd.automount" fs.options;
  mountTarget = fs:
    if lib.elem "_netdev" fs.options || lib.elem fs.fsType networkTypes
    then "remote-fs.target"
    else "local-fs.target";

  mountUnit =
    fs:
    let
      has = opt: lib.elem opt fs.options;
      remote = has "_netdev" || lib.elem fs.fsType networkTypes;
      target = mountTarget fs;
      auto = !(has "noauto") && !(isAutomount fs);
      # nofail: a missing device must not hold up the boot
      optional = has "nofail";
      isBind = has "bind" || has "rbind";
      check = !fs.noCheck && !isBind && lib.hasPrefix "/dev/" (device fs) && !(lib.elem fs.fsType noFsck);
    in
    {
      what = device fs;
      where = fs.mountPoint;
      type = fs.fsType;
      options = lib.concatStringsSep "," fs.options;
      wantedBy = lib.optional (auto && optional) target;
      requiredBy = lib.optional (auto && !optional) target;
      before = [ target ];
      after = lib.optionals remote [
        "network-online.target"
        "network.target"
      ];
      wants = lib.optional remote "network-online.target";
      mountConfig = lib.optionalAttrs check { X-Fsck = true; };
    };

  automountUnit = fs:
    let
      target = mountTarget fs;
      optional = lib.elem "nofail" fs.options;
      prefix = "x-systemd.idle-timeout=";
      idle = lib.findFirst (lib.hasPrefix prefix) null fs.options;
    in
    {
      where = fs.mountPoint;
      wantedBy = lib.optional optional target;
      requiredBy = lib.optional (!optional) target;
      before = lib.optional (!optional) target;
      automountConfig = lib.optionalAttrs (idle != null) {
        TimeoutIdleSec = lib.removePrefix prefix idle;
      };
    };

  # NixOS generates these swap units at boot with zram-generator. Our unit
  # database is static. Keep the upstream setup template and its config for
  # the size, compression algorithm and writeback device.
  zram = config.zramSwap;
  zramDevices = lib.optionals (zram.enable && !config.boot.isContainer) (
    map (i: "zram${toString i}") (lib.range 0 (zram.swapDevices - 1))
  );
  zramUnit = name: {
    name = "dev-${name}.swap";
    value = {
      wantedBy = [ "swap.target" ];
      text = ''
        [Unit]
        Description=Compressed swap on /dev/${name}
        DefaultDependencies=no
        Requires=systemd-zram-setup@${name}.service
        After=systemd-zram-setup@${name}.service
        Before=swap.target

        [Swap]
        What=/dev/${name}
        Priority=${toString zram.priority}
      '';
    };
  };

  swapUnit = sw: {
    name = "${escapeSystemdPath sw.realDevice}.swap";
    value = {
      wantedBy = [ "swap.target" ];
      text = ''
        [Unit]
        Description=Swap on ${sw.realDevice}
        DefaultDependencies=no
        Before=swap.target

        [Swap]
        What=${sw.realDevice}
        ${lib.optionalString (sw.priority != null) "Priority=${toString sw.priority}"}
        Options=${
          lib.concatStringsSep "," (
            sw.options
            ++ lib.optional (sw.discardPolicy != null) (
              "discard" + lib.optionalString (sw.discardPolicy != "both") "=${toString sw.discardPolicy}"
            )
          )
        }
      '';
    };
  };
in

{
  config = {
    systemd.mounts = map mountUnit mountedLater;
    systemd.automounts = map automountUnit (lib.filter isAutomount mountedLater);
    systemd.units = lib.listToAttrs (
      map swapUnit config.swapDevices ++ map zramUnit zramDevices
    );
    boot.kernelModules =
      lib.optional (config.systemd.automounts != [ ]) "autofs"
      ++ lib.optional (zramDevices != [ ]) "zram";
    boot.extraModprobeConfig = lib.mkIf (lib.length zramDevices > 1) ''
      options zram num_devices=${toString zram.swapDevices}
    '';
  };
}
