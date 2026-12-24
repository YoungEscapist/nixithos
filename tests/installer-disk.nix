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
  diskScript = pkgs.writeShellScript "installer-disk-stage" (
    "export PATH=" + path + ":$PATH\n"
    + builtins.head (lib.splitString "# --- 2. the configuration" (builtins.readFile ../pkgs/nixith-installer/install.sh))
  );
  diskStage = "${pkgs.runCommand "installer-disk-backend" { } ''
    mkdir "$out"
    cp ${diskScript} "$out/install.sh"
    cp ${../pkgs/nixith-installer/layout.sh} "$out/layout.sh"
  ''}/install.sh";
in {
  name = "installer-disk";
  nodes.machine = { pkgs, ... }: {
    imports = [ ./configs/minimal-node.nix ];
    virtualisation.emptyDiskImages = [ 2048 8192 ];
    virtualisation.vlans = [ ];
    networking.useDHCP = false;
    virtualisation.qemu.networkingOptions = lib.mkForce [ "-nic none" ];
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
    with subtest("New GPT and file systems on a second disposable disk"):
        disk = "/dev/vdc"
        capacity = machine.succeed(f"blockdev --getsize64 {disk}").strip()
        custom = f"NI_DISK={disk} NI_DISK_BYTES={capacity} "
        split = custom + "NI_MODE=split NI_FIRMWARE=efi NI_LAYOUT=root:ext4:4096,home:ext4:1024,nix:btrfs:1536,swap:swap:510 "
        machine.succeed(split + "${diskStage}")
        for i, mount, fs in [(1, "/boot", "vfat"), (2, "", "ext4"), (3, "/home", "ext4"), (4, "/nix", "btrfs")]:
            machine.succeed(f"findmnt -rn -S {disk}{i} -M /mnt{mount} -t {fs}")
        machine.succeed("blkid -p -s TYPE -o value /dev/vdc5 | grep -qx swap")
        machine.succeed("echo efi > /mnt/boot/marker; echo old > /mnt/marker; echo sample > /mnt/home/marker; echo store > /mnt/nix/marker")
        machine.fail(split + "${diskStage}")
        machine.succeed("grep -qx old /mnt/marker; umount -R /mnt")
        machine.succeed("sfdisk --dump /dev/vdc > /run/gpt-orig")
        def assignment(n: int, role: str, action: str) -> str:
            uid = machine.succeed(f"lsblk -dnro PARTUUID {disk}{n}").strip()
            size = machine.succeed(f"blockdev --getsize64 {disk}{n}").strip()
            return f"{role}:{action}:{n}:{uid}:{size}"
        esp = assignment(1, "boot", "keep")
        system = assignment(2, "root", "btrfs")
        home = assignment(3, "home", "keep")
        existing = custom + "NI_MODE=existing NI_FIRMWARE=efi NI_LAYOUT="
        command = existing + f"{esp},{system},{home} ${diskStage}"
    with subtest("A stale, mounted or wrongly assigned partition cancels the entire operation"):
        machine.fail(command.replace(capacity, "9000000000"))
        machine.fail(command.replace(home.split(":")[3], "00000000-0000-4000-8000-000000000001"))
        machine.fail(existing + assignment(1, "root", "ext4") + "," + assignment(2, "boot", "keep") + " ${diskStage}")
        machine.succeed("mkdir -p /run/busy; mount /dev/vdc3 /run/busy")
        machine.fail(command)
        machine.succeed("umount /run/busy; mount /dev/vdc2 /run/busy; grep -qx old /run/busy/marker && umount /run/busy")
    with subtest("Reuse GPT, EFI and home, leave an unselected partition untouched"):
        print(machine.succeed(command))
        machine.succeed("findmnt -rn -M /mnt -t btrfs && test ! -f /mnt/marker")
        machine.succeed("grep -qx efi /mnt/boot/marker && grep -qx sample /mnt/home/marker")
        machine.succeed("mount /dev/vdc4 /run/busy; grep -qx store /run/busy/marker && umount /run/busy")
        machine.succeed("sfdisk --dump /dev/vdc | cmp /run/gpt-orig -")
        machine.succeed("umount -R /mnt")
    with subtest("BIOS boot partition with unused space"):
        machine.succeed(custom + "NI_MODE=split NI_FIRMWARE=bios NI_LAYOUT=root:ext4:4096,home:btrfs:1024 ${diskStage}")
        machine.succeed("lsblk -dnro PARTTYPE /dev/vdc1 | grep -ix 21686148-6449-6E6F-744E-656564454649")
        machine.succeed("findmnt -rn -M /mnt/home -t btrfs && ! mountpoint -q /mnt/boot")
        machine.succeed("umount -R /mnt")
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
