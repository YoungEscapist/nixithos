#!/usr/bin/env bash
# Installation backend for the Rust TUI: partitions
# and formats the disk (or takes what is mounted on /mnt), writes
# /etc/nixith/configuration.nix and runs `nixith install`.
#
# Everything comes in the environment (NI_*, see the list below); a disk
# passphrase comes on a file descriptor (NI_LUKS_FD), never in the
# environment or a file. The
# installer reads the standard output: "::step N TEXT" starts a step,
# "::done" ends it all, "::fail TEXT" says what went wrong; every other line
# is the log.
#
#   NI_DRY=1 install.sh    the plan and configuration.nix, nothing done
#
# Disk layouts (NI_MODE=erase):
#   ESP (1 GiB, not encrypted) + the system: ext4, or btrfs with the
#   subvolumes @ (/), @home, @nix, @log (/var/log) and @snapshots
#   (/.snapshots).  NI_ENCRYPT=1 puts the system in a LUKS2 container
#   (cryptroot); the boot loader reads its kernel and initrd from the ESP,
#   so it works with systemd-boot, Limine and GRUB (EFI), not with BIOS.
set -euo pipefail

: "${NI_USERSPACE:=glibc}"    # glibc + GNU | musl + BusyBox
: "${NI_MODE:=erase}"        # erase | split | existing | manual (pre-mounted /mnt)
: "${NI_LAYOUT:=}"           # split: role:fs:MiB, existing: role:fs:partn:partuuid:bytes
: "${NI_DISK_BYTES:=}"       # capacity seen by the UI before confirmation
: "${NI_DISK:=}"             # /dev/sdX: erased, or the BIOS boot disk
: "${NI_FS:=ext4}"           # ext4 | btrfs (with subvolumes and snapshots)
: "${NI_ENCRYPT:=0}"         # 1: LUKS2 around the system partition
: "${NI_LUKS_FD:=}"          # the file descriptor the passphrase is read from
: "${NI_FIRMWARE:=efi}"      # efi | bios
: "${NI_TZ:=UTC}"
: "${NI_LOCALE:=en_US.UTF-8}"
: "${NI_KB_LAYOUT:=us}"      # xkb, e.g. "us,ru"
: "${NI_KB_OPTIONS:=}"       # xkb, e.g. "grp:alt_shift_toggle"
: "${NI_CONSOLE_KEYMAP:=us}"
: "${NI_CYRILLIC:=0}"        # a console font with Cyrillic
: "${NI_FULLNAME:=}"
: "${NI_USER:=user}"
: "${NI_USER_HASH:=!}"       # crypt(3) hashes, made by the installer
: "${NI_ROOT_HASH:=!}"
: "${NI_HOST:=nixith}"
: "${NI_AUTOLOGIN:=0}"
: "${NI_DESKTOP:=none}"      # iwc dwr gnome plasma hyprland niri | none
: "${NI_DM:=ly}"             # ly | greetd | sddm | none
: "${NI_SHELL:=bash}"        # bash zsh fish nushell
: "${NI_LOADER:=systemd-boot}"  # systemd-boot limine grub refind (UEFI)
: "${NI_KERNEL:=linuxPackages}"  # pkgs.<this>: linuxPackages_latest, _zen...
: "${NI_INIT:=s6}"            # s6 dinit runit openrc finit ninit (nixithos.init)
: "${NI_CHANNEL:=stable}"     # stable | unstable: the nixpkgs of the system
: "${NI_PINS:=}"              # where the tree's nixpkgs*.json are (the installer sets it)
: "${NI_UNFREE:=0}"
: "${NI_NM_KEEP:=}"          # NetworkManager profiles to keep, a file a line
: "${NI_DRY:=0}"
: "${NI_PROFILE:=}"
: "${NI_SECURITY_GROUPS:=}"  # comma-separated group IDs, empty uses the profile defaults
root=/mnt

step() { echo "::step $1 $2"; }
fail() {
    echo "::fail $*"
    exit 1
}
run() {
    echo "\$ $*"
    if [ "$NI_DRY" != 1 ]; then "$@"; fi
}

case $NI_USERSPACE in
    glibc) ;;
    musl)
        backend_dir=$(dirname "${BASH_SOURCE[0]}")
        source "$backend_dir/musl.sh"
        musl_preflight "$backend_dir/musl"
        ;;
    *) fail "Unknown NI_USERSPACE: $NI_USERSPACE" ;;
esac

# Check the selected module before any disk operation.
profile_import=
if [ -n "$NI_PROFILE" ]; then
    [[ "$NI_PROFILE" =~ ^[a-z][a-z0-9_-]{0,47}$ ]] || fail "Invalid installation profile"
    profile_dir=$(dirname "${BASH_SOURCE[0]}")/profiles/$NI_PROFILE
    [ -r "$profile_dir/default.nix" ] || fail "Unknown installation profile: $NI_PROFILE"
    profile_import="./profiles/$NI_PROFILE"
fi

# Accept only group IDs from this build of the built-in profile.
security_groups=()
if [ -n "$NI_SECURITY_GROUPS" ]; then
    catalog=$(dirname "${BASH_SOURCE[0]}")/security-groups
    [[ "$NI_PROFILE" == cybersecurity && -r "$catalog" ]] || fail "No security groups for this profile"
    [[ "$NI_SECURITY_GROUPS" =~ ^[a-z]+(,[a-z]+)*$ ]] || fail "Invalid security group list"
    IFS=, read -ra security_groups <<< "$NI_SECURITY_GROUPS"
    seen=,
    for group in "${security_groups[@]}"; do
        grep -Fxq -- "$group" "$catalog" || fail "Unknown security group"
        [[ "$seen" != *",$group,"* ]] || fail "Duplicate security group"
        seen+="$group,"
    done
fi

# (goes into configuration.nix as it is)
case $NI_DM in
    ly | greetd | sddm | none) ;;
    *) fail "Unknown display manager: $NI_DM" ;;
esac
case $NI_DESKTOP in
    iwc | iwc-caelestia | dwr | gnome | plasma | hyprland | niri | none) ;;
    *) fail "Unknown desktop: $NI_DESKTOP" ;;
esac
case $NI_KERNEL in
    linuxPackages | linuxPackages_[a-z0-9_]*) ;;
    *) fail "NI_KERNEL: $NI_KERNEL is not a kernel of nixpkgs" ;;
esac
case $NI_INIT in
    s6 | dinit | runit | openrc | finit | ninit) ;;
    *) fail "NI_INIT: $NI_INIT is not an init system of NixithOS (s6, dinit, runit, openrc, finit, ninit)" ;;
esac
case $NI_CHANNEL in
    stable)
        pin=
        if [ -n "$NI_PINS" ]; then
            pin=$NI_PINS/nixpkgs.json
            [ -r "$pin" ] || fail "NI_CHANNEL=stable: no $pin (NI_PINS)"
        fi
        ;;
    unstable)
        pin=$NI_PINS/nixpkgs-unstable.json
        [ "$NI_LOADER" != refind ] || fail "rEFInd is unavailable on unstable"
        [ -r "$pin" ] || fail "NI_CHANNEL=unstable: no $pin (NI_PINS)"
        ;;
    *) fail "NI_CHANNEL: $NI_CHANNEL is not a release of NixithOS (stable, unstable)" ;;
esac
case $NI_FS in
    ext4 | btrfs) ;;
    *) fail "NI_FS: $NI_FS is not a file system the installer makes (ext4, btrfs)" ;;
esac
case $NI_FIRMWARE in efi | bios) ;; *) fail "invalid NI_FIRMWARE: $NI_FIRMWARE" ;; esac
case $NI_MODE in erase | split | existing | manual) ;; *) fail "invalid NI_MODE: $NI_MODE" ;; esac
case $NI_ENCRYPT in 0 | 1) ;; *) fail "invalid NI_ENCRYPT: $NI_ENCRYPT" ;; esac
if [ "$NI_ENCRYPT" = 1 ]; then
    [ "$NI_MODE" = erase ] || fail "disk encryption is for a disk the installer erases and partitions itself"
    [ "$NI_FIRMWARE" = efi ] || fail "an encrypted disk needs UEFI: the boot loader reads the kernel and initrd from the EFI system partition (GRUB on BIOS would need an unencrypted /boot)"
    if [ "$NI_DRY" != 1 ]; then
        [[ $NI_LUKS_FD =~ ^(0|[3-9]|[1-9][0-9]+)$ ]] || fail "NI_LUKS_FD must be stdin or an open descriptor >= 3"
        # The Rust UI supplies a pipe on stdin. The script itself is read from
        # a file, so stdin can be reserved for the passphrase.
        if [ "$NI_LUKS_FD" = 0 ]; then
            exec 3<&0 </dev/null
            NI_LUKS_FD=3
        fi
        [ ! -e /dev/mapper/cryptroot ] || fail "/dev/mapper/cryptroot is already in use; close it manually before erasing another disk"
        # Validate the key before unmounting or writing anything to the disk.
        IFS= read -r -u "$NI_LUKS_FD" luks_pass || [ -n "${luks_pass:-}" ] || fail "no passphrase on descriptor $NI_LUKS_FD"
        eval "exec $NI_LUKS_FD<&-"
        [ -n "$luks_pass" ] || fail "the passphrase is empty"
        trap 'unset luks_pass' EXIT
    fi
fi
# the name of the LUKS container in /dev/mapper
luks_name=cryptroot

# a Nix string
nix() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//\$\{/\\\$\{}
    printf '"%s"' "$s"
}

# the n-th partition of a disk: sda1, nvme0n1p1, mmcblk0p1
part() {
    case $1 in
        *[0-9]) echo "$1p$2" ;;
        *) echo "$1$2" ;;
    esac
}

config() {
    local state_version
    state_version=$(version) || fail "could not determine the NixithOS release"
    cat << EOF
# Edit this configuration file to define what should be installed on
# your system. Run \`nixith manual\` for the NixithOS handbook and
# \`man configuration.nix\` for options on installed systems. Apply
# changes with \`sudo nixith switch\`.

{ config, pkgs, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix${profile_import:+
      $profile_import}
    ];

EOF
    if (( ${#security_groups[@]} )); then
        printf '  nixithos.profiles.cybersecurity.groups = ['
        printf ' "%s"' "${security_groups[@]}"
        printf ' ];\n\n'
    fi
    if [ "$NI_FIRMWARE" = bios ]; then
        cat << EOF
  # The boot loader: GRUB.
  boot.loader.grub.enable = true;
  boot.loader.grub.device = $(nix "$NI_DISK");
  boot.loader.grub.useOSProber = true;

EOF
    else
        case $NI_LOADER in
            limine)
                cat << 'EOF'
  # The boot loader: Limine.
  boot.loader.limine.enable = true;
  boot.loader.limine.efiSupport = true;
  boot.loader.efi.canTouchEfiVariables = true;

EOF
                ;;
            grub)
                cat << 'EOF'
  # The boot loader: GRUB.
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "nodev";
  boot.loader.grub.efiSupport = true;
  boot.loader.grub.useOSProber = true;
  boot.loader.efi.canTouchEfiVariables = true;

EOF
                ;;
            refind)
                cat << 'EOF'
  # The boot loader: rEFInd.
  boot.loader.refind.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # (unlike the others, rEFInd's module leaves GRUB on)
  boot.loader.grub.enable = false;

EOF
                ;;
            *)
                cat << 'EOF'
  # The boot loader: systemd-boot.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

EOF
                ;;
        esac
    fi
    if [ "$NI_KERNEL" = linuxPackages ]; then
        cat << 'EOF'
  # The kernel: the long-term one NixOS uses by default.  Another one, e.g.
  # the newest: boot.kernelPackages = pkgs.linuxPackages_latest;

EOF
    else
        cat << EOF
  # The kernel.
  boot.kernelPackages = pkgs.$NI_KERNEL;

EOF
    fi
    if [ "$NI_INIT" = s6 ]; then
        cat << 'EOF'
  # The init system: s6 (s6-linux-init and s6-rc), the default.
  # Alternatives: nixithos.init = "dinit", "runit", "openrc", "finit" or "ninit" (after a reboot).

EOF
    else
        cat << EOF
  # The init system: $NI_INIT, in place of s6 (the default).
  nixithos.init = "$NI_INIT";

EOF
    fi
    cat << EOF
  networking.hostName = $(nix "$NI_HOST");

  # Enable networking (use \`nmtui\` to connect after installation).
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = $(nix "$NI_TZ");

  # Select internationalisation properties.
  i18n.defaultLocale = $(nix "$NI_LOCALE");

  # Configure the keyboard layout.
  services.xserver.xkb = {
    layout = $(nix "$NI_KB_LAYOUT");
    variant = "";
    options = $(nix "$NI_KB_OPTIONS");
  };
  console.keyMap = $(nix "$NI_CONSOLE_KEYMAP");

EOF
    if [ "$NI_CYRILLIC" = 1 ]; then
        cat << 'EOF'
  # Cyrillic and block drawing from the initrd onward.
  console.font = "nixith-8x16";
  console.packages = [ pkgs.nixithos.consoleFont pkgs.terminus_font ];
  console.earlySetup = true;

EOF
    fi
    if [ "$NI_FS" = btrfs ] && [ "$NI_MODE" = erase ]; then
        cat << 'EOF'
  # btrfs: the subvolumes @ (/), @home, @nix, @log and @snapshots are in
  # hardware-configuration.nix.  Compression and no access times for all of
  # them; a read-only snapshot of / and /home before every switch (`nixith
  # snapshots` lists them, the last ten are kept).
  fileSystems."/".options = [ "compress=zstd" "noatime" ];
  fileSystems."/home".options = [ "compress=zstd" "noatime" ];
  fileSystems."/nix".options = [ "compress=zstd" "noatime" ];
  fileSystems."/var/log".options = [ "compress=zstd" "noatime" ];
  fileSystems."/.snapshots".options = [ "compress=zstd" "noatime" ];
  nixithos.snapshots.enable = true;

EOF
    fi
    if [ -n "$swap_uuid" ]; then
        cat << EOF
  swapDevices = [ { device = "/dev/disk/by-uuid/$swap_uuid"; } ];

EOF
    fi
    cat << 'EOF'
  # Swap in compressed memory.
  zramSwap.enable = true;

EOF
    if [ "$NI_DESKTOP" != none ]; then
        local dmname
        case $NI_DM in
            greetd) dmname="greetd (tuigreet)" ;;
            none) dmname="the console (no display manager)" ;;
            sddm) dmname=SDDM ;;
            *) dmname=$NI_DM ;;
        esac
        cat << EOF
  # The desktop of NixithOS: $NI_DESKTOP, logged into through $dmname.
  nixithos.desktop.$NI_DESKTOP.enable = true;
  nixithos.desktop.displayManager = "$NI_DM";
  nixithos.utilities.enable = true;

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Install firefox.
  programs.firefox.enable = true;

EOF
    fi
    cat << EOF
  # Define a user account.
  users.users.$(nix "$NI_USER") = {
    isNormalUser = true;
    description = $(nix "$NI_FULLNAME");
    extraGroups = [ "networkmanager" "wheel" "video" "audio" ];
    # (the password given in the installer; \`passwd\` changes it)
    initialHashedPassword = $(nix "$NI_USER_HASH");
  };
  users.users.root.initialHashedPassword = $(nix "$NI_ROOT_HASH");

EOF
    case $NI_SHELL in
        zsh)
            cat << EOF
  # The users' shell: zsh (without the questions of its zsh-newuser-install
  # on the first start, before there is a ~/.zshrc).
  programs.zsh.enable = true;
  programs.zsh.shellInit = "zsh-newuser-install() { unfunction zsh-newuser-install; }";
  users.users.$(nix "$NI_USER").shell = pkgs.zsh;

EOF
            ;;
        fish)
            cat << EOF
  # The users' shell: fish.
  programs.fish.enable = true;
  users.users.$(nix "$NI_USER").shell = pkgs.fish;

EOF
            ;;
        nushell)
            cat << EOF
  # The users' shell: nushell.
  environment.shells = [ pkgs.nushell ];
  users.users.$(nix "$NI_USER").shell = pkgs.nushell;

EOF
            ;;
    esac
    if [ "$NI_AUTOLOGIN" = 1 ]; then
        if [ "$NI_DESKTOP" != none ] && [ "$NI_DM" != none ]; then
            cat << EOF
  # Enable automatic login for the user.
  services.displayManager.autoLogin.enable = true;
  services.displayManager.autoLogin.user = $(nix "$NI_USER");

EOF
        else
            cat << EOF
  # Enable automatic login for the user.
  services.getty.autologinUser = $(nix "$NI_USER");

EOF
        fi
    fi
    if [ "$NI_UNFREE" = 1 ]; then
        cat << 'EOF'
  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

EOF
    fi
    cat << EOF
  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  # environment.systemPackages = with pkgs; [
  #   vim
  #   wget
  # ];

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;

  # Keep the first installation's compatibility defaults when upgrading.
  system.stateVersion = "$state_version";
}
EOF
}

version() {
    local v=""
    if [ -n "$pin" ] && [ -e "$pin" ]; then
        v=$(sed -n 's/.*"release": *"\([0-9.]*\)".*/\1/p' "$pin")
    elif [ -z "$pin" ] && [ -r "$NI_PINS/nixpkgs.json" ]; then
        v=$(sed -n 's/.*"release": *"\([0-9.]*\)".*/\1/p' "$NI_PINS/nixpkgs.json")
    else
        v=$(nixith version 2> /dev/null) || return 1
    fi
    [[ $v =~ ^[0-9]{2}\.[0-9]{2} ]] || return 1
    printf '%s\n' "${v:0:5}"
}

# --- 1. the disk -------------------------------------------------------------

swap_uuid=
if [[ $NI_MODE == split || $NI_MODE == existing ]]; then
    source "$(dirname "${BASH_SOURCE[0]}")/layout.sh"
    layout_validate
elif [[ -n $NI_LAYOUT ]]; then
    fail "Unexpected partition plan"
fi

if [ "$NI_DRY" = 1 ]; then
    echo "== the plan"
fi

step 1 "Preparing the disk"
if [[ $NI_MODE == split || $NI_MODE == existing ]]; then
    layout_prepare
elif [ "$NI_MODE" = erase ]; then
    [ -b "$NI_DISK" ] || [ "$NI_DRY" = 1 ] || fail "$NI_DISK is not a disk"
    if [ "$NI_DRY" != 1 ]; then
        # nothing of the disk may stay mounted or in use
        umount -R "$root" 2> /dev/null || true
        for p in $(lsblk -lnpo NAME "$NI_DISK" | tail -n +2); do
            umount "$p" 2> /dev/null || true
            swapoff "$p" 2> /dev/null || true
        done
    fi
    run wipefs -af "$NI_DISK"
    if [ "$NI_FIRMWARE" = efi ]; then
        echo "\$ sfdisk $NI_DISK: GPT, 1 GiB EFI system partition, the rest for the system"
        [ "$NI_DRY" = 1 ] || printf 'label: gpt\nsize=1GiB, type=uefi, name=boot\ntype=linux, name=nixith\n' |
            sfdisk --wipe always --wipe-partitions always "$NI_DISK"
    else
        echo "\$ sfdisk $NI_DISK: GPT, 1 MiB BIOS boot partition for GRUB, the rest for the system"
        [ "$NI_DRY" = 1 ] || printf 'label: gpt\nsize=1MiB, type=21686148-6449-6E6F-744E-656564454649, name=bios\ntype=linux, name=nixith\n' |
            sfdisk --wipe always --wipe-partitions always "$NI_DISK"
    fi
    run partprobe "$NI_DISK" || true
    run udevadm settle
    boot=$(part "$NI_DISK" 1)
    system=$(part "$NI_DISK" 2)

    step 2 "Creating file systems"
    if [ "$NI_FIRMWARE" = efi ]; then
        run mkfs.fat -F 32 -n BOOT "$boot"
    fi
    fsdev=$system
    if [ "$NI_ENCRYPT" = 1 ]; then
        # The passphrase is read from its descriptor into a shell variable
        # (never an argument, an environment variable or a file) and goes to
        # cryptsetup on its standard input, without a newline.
        echo "\$ cryptsetup luksFormat --type luks2 $system (the passphrase from descriptor $NI_LUKS_FD)"
        echo "\$ cryptsetup open $system $luks_name"
        if [ "$NI_DRY" != 1 ]; then
            printf %s "$luks_pass" | cryptsetup luksFormat --type luks2 --batch-mode --key-file - "$system" ||
                fail "cryptsetup luksFormat failed"
            printf %s "$luks_pass" | cryptsetup open --type luks2 --key-file - "$system" "$luks_name" ||
                fail "cryptsetup open failed"
            luks_pass=
            unset luks_pass
        fi
        fsdev=/dev/mapper/$luks_name
    fi
    if [ "$NI_FS" = btrfs ]; then
        run mkfs.btrfs -f -L nixith "$fsdev"
    else
        run mkfs.ext4 -F -L nixith "$fsdev"
    fi
    run udevadm settle
    if [ "$NI_FS" = btrfs ]; then
        # one subvolume for each thing that is rolled back, kept or backed up
        # on its own
        echo "\$ btrfs subvolumes: @ @home @nix @log @snapshots"
        run mount "$fsdev" "$root"
        for sv in @ @home @nix @log @snapshots; do
            run btrfs subvolume create "$root/$sv"
        done
        run umount "$root"
        bopts=compress=zstd,noatime
        run mount -o "subvol=@,$bopts" "$fsdev" "$root"
        run mkdir -p "$root/home" "$root/nix" "$root/var/log" "$root/.snapshots"
        run mount -o "subvol=@home,$bopts" "$fsdev" "$root/home"
        run mount -o "subvol=@nix,$bopts" "$fsdev" "$root/nix"
        run mount -o "subvol=@log,$bopts" "$fsdev" "$root/var/log"
        run mount -o "subvol=@snapshots,$bopts" "$fsdev" "$root/.snapshots"
    else
        run mount "$fsdev" "$root"
    fi
    if [ "$NI_FIRMWARE" = efi ]; then
        run mkdir -p "$root/boot"
        run mount -o umask=0077 "$boot" "$root/boot"
    fi
else
    step 2 "Checking /mnt"
    [ "$NI_DRY" = 1 ] || mountpoint -q "$root" || fail "nothing is mounted on $root"
    if [ "$NI_FIRMWARE" = efi ] && [ "$NI_DRY" != 1 ]; then
        mountpoint -q "$root/boot" || fail "the EFI system partition is not mounted on $root/boot"
    fi
fi

# --- 2. the configuration ----------------------------------------------------

if [ "$NI_USERSPACE" = musl ]; then
    step 3 "Configuring musl + BusyBox (ash, dinit, ext4)"
    step 4 "Installing NixithOS and Limine UEFI"
    if [ "$NI_DRY" != 1 ]; then
        uuid=$(blkid -s UUID -o value "$fsdev")
        musl_deploy "$backend_dir/musl" "$root" "$uuid"
    fi
    step 5 "Finishing"
    run sync
    echo "::done"
    exit 0
fi

step 3 "Writing the configuration"
run nixith generate-config --root "$root"
if [ "$NI_DRY" = 1 ]; then
    echo "== $root/etc/nixith/configuration.nix"
    config | sed '/hashedPassword\|initialHashedPassword/d'
    if [ -n "$pin" ]; then echo "== $root/etc/nixith/nixpkgs.json: a copy of $pin"; fi
else
    if [ -n "$profile_import" ]; then
        profiles="$root/etc/nixith/profiles"
        [ ! -L "$profiles" ] || fail "Profiles directory cannot be a symbolic link"
        mkdir -p "$profiles"
        dest="$profiles/$NI_PROFILE"
        [ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "Profile already exists: $dest"
        cp -r "$profile_dir" "$dest"
        chmod -R u+w "$dest"
    fi
    config > "$root/etc/nixith/configuration.nix"
    # the release: `nixith install` and every later `nixith switch` build
    # with the nixpkgs this file names (`nixith channel` changes it)
    if [ -n "$pin" ]; then
        install -m 0644 "$pin" "$root/etc/nixith/nixpkgs.json"
        echo "nixpkgs: $(tr -d '\n' < "$pin")"
    fi
    sed 's/^/  /' "$root/etc/nixith/configuration.nix" | grep -v 'HashedPassword'
fi

# --- 3. the installation -----------------------------------------------------

step 4 "Installing NixithOS"
# (Nix wants its build directory without world-writable parents.)  A
# download can break off (a TLS reset from the binary cache, a flaky Wi-Fi):
# then what failed is built from source instead (fallback), and the whole
# command is tried again, keeping what it already has in /mnt.
for attempt in 1 2 3; do
    if run nixith install --root "$root" --no-root-passwd \
        --option build-dir /nix/var/nix/builds \
        --option fallback true \
        --option download-attempts 10 \
        --option connect-timeout 20; then
        break
    fi
    [ "$attempt" = 3 ] && fail "nixith install failed three times"
    echo "== nixith install failed; trying again ($((attempt + 1)) of 3)"
    sleep 5
done

step 5 "Finishing"
# The connections made in the installer (Wi-Fi with its password, a fixed
# address, PPPoE): the installed system comes up with them.  Root's only, as
# NetworkManager keeps them.
if [ -n "$NI_NM_KEEP" ]; then
    run install -d -m 0700 "$root/etc/NetworkManager/system-connections"
    while IFS= read -r f; do
        if [ -n "$f" ]; then
            run install -m 0600 "$f" "$root/etc/NetworkManager/system-connections/"
        fi
    done <<< "$NI_NM_KEEP"
fi
run sync
echo "::done"
