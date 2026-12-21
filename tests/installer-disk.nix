# Exercise the installer's actual disk preparation on a disposable VM disk.
# The full profile stops before generation. The musl path runs to completion.
{ pkgs, lib, ... }:
let
  path = lib.makeBinPath [ pkgs.coreutils pkgs.util-linux pkgs.parted pkgs.dosfstools
    pkgs.e2fsprogs pkgs.btrfs-progs pkgs.cryptsetup pkgs.gnugrep ];
  backend = pkgs.runCommand "installer-musl-backend" { } ''
    mkdir "$out"
    cp ${../pkgs/nixith-installer/install.sh} "$out/install.sh"
    cp ${../pkgs/nixith-installer/musl.sh} "$out/musl.sh"
    ln -s ${import ../musl/installer.nix { }} "$out/musl"
  '';
  diskStage = pkgs.writeShellScript "installer-disk-stage" (
    "export PATH=" + path + ":$PATH\n"
    + builtins.head (lib.splitString "# --- 2. the configuration" (builtins.readFile ../pkgs/nixith-installer/install.sh))
  );
in {
  name = "installer-disk";
  nodes.machine = { pkgs, ... }: {
    imports = [ ./configs/minimal-node.nix ];
    virtualisation.emptyDiskImages = [ 2048 ];
    virtualisation.memorySize = 2048;
    boot.kernelModules = [ "dm_crypt" ];
    environment.systemPackages = [ pkgs.cryptsetup pkgs.btrfs-progs ];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("mkdir -p /mnt; head -c 1048576 /dev/vdb | sha256sum > /run/disk-before")
    env = "NI_MODE=erase NI_DISK=/dev/vdb NI_FIRMWARE=efi "
    machine.fail(env + "NI_FIRMWARE=invalid ${diskStage}")
    machine.fail(env + "NI_FIRMWARE=bios NI_ENCRYPT=1 ${diskStage}")
    machine.fail(env + "NI_ENCRYPT=1 NI_LUKS_FD=3 ${diskStage} 3</dev/null")
    machine.succeed("head -c 1048576 /dev/vdb | sha256sum | cmp /run/disk-before -")
    for fs in ("ext4", "btrfs"):
        for encrypted in (0, 1):
            with subtest(f"{fs}, encrypted={encrypted}"):
                settings = env + f"NI_FS={fs} NI_ENCRYPT={encrypted} "
                key = "printf '%s\\n' test-disk-only"
                if fs == "btrfs":
                    command = key + " | " + settings + "NI_LUKS_FD=0 ${diskStage}"
                else:
                    command = settings + "NI_LUKS_FD=3 ${diskStage} 3< <(" + key + ")"
                machine.succeed(command)
                machine.succeed(f"test $(findmnt -n -o FSTYPE /mnt) = {fs}; mountpoint /mnt/boot")
                if fs == "btrfs":
                    for mount, subvol in (("", "@"), ("/home", "@home"), ("/nix", "@nix"), ("/var/log", "@log"), ("/.snapshots", "@snapshots")):
                        machine.succeed(f"findmnt -n -o FSROOT /mnt{mount} | grep -qx /{subvol}")
                machine.succeed("echo kept > /mnt/protected")
                if encrypted:
                    machine.succeed("cryptsetup isLuks /dev/vdb2")
                    machine.fail(command)
                    machine.succeed("grep -qx kept /mnt/protected")
                else:
                    machine.fail("cryptsetup isLuks /dev/vdb2")
                machine.succeed("umount -R /mnt")
                if encrypted:
                    machine.succeed("cryptsetup close cryptroot")
    with subtest("musl installs on the empty VM disk"):
        command = env + "NI_USERSPACE=musl PATH=${path}:$PATH ${pkgs.bash}/bin/bash ${backend}/install.sh"
        machine.fail(command)  # locked or unsupported hashes must fail before partitioning
        machine.succeed("hash=$(${pkgs.openssl}/bin/openssl passwd -6 test-only); NI_ROOT_HASH=$hash NI_USER_HASH=$hash " + command)
        machine.succeed("test -x /mnt/init && test -f /mnt/etc/nixith-musl && test ! -e /mnt/bin/bash")
        machine.succeed("test -s /mnt/boot/EFI/BOOT/BOOTX64.EFI && test -s /mnt/boot/initrd && test -s /mnt/boot/vmlinuz")
        machine.succeed("grep -F root=UUID=$(blkid -s UUID -o value /dev/vdb2) /mnt/boot/limine.conf")
        machine.succeed("test $(stat -c %a /mnt/etc/shadow) = 600 && test $(stat -c %u /mnt/home/user) = 1000")
        machine.succeed("umount -R /mnt")
    machine.shutdown()
  '';
}
