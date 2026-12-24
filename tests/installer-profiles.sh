#!/usr/bin/env bash
# Test the packaged backend in dry mode, including rejection before disk steps.
set -euo pipefail
backend=$1/libexec/nixith-installer
export NI_PINS="$1/share/nixith-installer/pins" NI_DRY=1 NI_DISK=/dev/example NI_DESKTOP=iwc-caelestia
test -r "$backend/profiles/cybersecurity/catalog.nix"
test -r "$backend/profiles/cybersecurity/packages.nix"
for name in developer gaming cybersecurity; do
    test -r "$backend/profiles/$name/default.nix"
    plan=$(NI_PROFILE="$name" bash "$backend/install.sh")
    grep -F "./profiles/$name" <<< "$plan"
    grep -F 'nixithos.desktop.iwc-caelestia.enable = true;' <<< "$plan"
    grep -F '::done' <<< "$plan"
done
plan=$(NI_DM=sddm bash "$backend/install.sh")
grep -F 'nixithos.desktop.displayManager = "sddm";' <<< "$plan"
for setting in NI_DM=unknown NI_DESKTOP=unknown; do
    if output=$(env "$setting" bash "$backend/install.sh"); then exit 1; fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
plan=$(NI_PROFILE=cybersecurity NI_SECURITY_GROUPS=detection,logs bash "$backend/install.sh")
grep -F 'nixithos.profiles.cybersecurity.groups = [ "detection" "logs" ];' <<< "$plan"
for groups in unknown logs,logs logs, ,logs logs,,backup 'logs files' 'logs"'; do
    if output=$(NI_PROFILE=cybersecurity NI_SECURITY_GROUPS="$groups" bash "$backend/install.sh"); then
        echo "Unexpected success for group list $groups" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
for name in "" developer; do
    if output=$(NI_PROFILE="$name" NI_SECURITY_GROUPS=logs bash "$backend/install.sh"); then
        echo "Unexpected group selection on $name" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
for name in missing ../developer 'delete/file' UPPER; do
    if output=$(NI_PROFILE="$name" bash "$backend/install.sh"); then
        echo "Unexpected success for $name" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
echo "PASS profiles, IWC + Caelestia and early rejection of invalid names"

for setting in NI_USERSPACE=other NI_MODE=manual NI_ENCRYPT=1 NI_FS=btrfs NI_FIRMWARE=bios NI_PROFILE=gaming NI_PROFILE=cybersecurity NI_USER=root; do
    if output=$(env NI_USERSPACE=musl NI_DESKTOP=none "$setting" bash "$backend/install.sh"); then
        echo "Unexpected musl success for $setting" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done

# Invalid layouts must fail before even the first disk preparation step.
rejected() {
    local output
    if output=$(env NI_MODE=split NI_DISK_BYTES=8589934592 "$@" bash "$backend/install.sh"); then
        echo "Unexpected acceptance of a bad partition plan" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
}
for layout in "" "home:ext4:4096" "root:ext4:1024" "root:ext4:7167" \
    "root:ext4:2048,root:btrfs:2048" "root:ext4:017" "root:swap:4096" \
    "root:ext4:4096,nix:btrfs:64" "root:ext4:4096,swap:swap:32" \
    "root:ext4:4096,boot:keep:1024" "root:ext4:4096," "root:ext4:4096:extra" \
    "root:ext4:18446744073709551616" "root:ext4:4096,home:keep:1024"; do
    rejected "NI_LAYOUT=$layout"
done
rejected NI_LAYOUT=root:ext4:2048 NI_ENCRYPT=1
rejected NI_LAYOUT=root:ext4:2048 NI_DISK_BYTES=unknown
rejected NI_LAYOUT=root:ext4:2048 NI_DISK=../vda
rejected NI_LAYOUT=root:ext4:2048 NI_MODE=erase
boot=boot:keep:1:10000000-0000-4000-8000-000000000001:1073741824
rootfs=root:ext4:2:10000000-0000-4000-8000-000000000002:4294967296
rejected NI_MODE=existing "NI_LAYOUT=$rootfs"
rejected NI_MODE=existing "NI_LAYOUT=$boot,$rootfs" NI_FIRMWARE=bios
rejected NI_MODE=existing "NI_LAYOUT=$boot,${rootfs/:2:/:1:}"
rejected NI_MODE=existing "NI_LAYOUT=$boot,${rootfs/0002:/0001:}"
rejected NI_MODE=existing "NI_LAYOUT=$boot,${rootfs/ext4/keep}"
rejected NI_MODE=existing "NI_LAYOUT=$boot,$rootfs:extra"
plan=$(NI_MODE=existing NI_DISK=/dev/nvme0n1 NI_DISK_BYTES=8589934592 NI_LAYOUT="$boot,$rootfs" bash "$backend/install.sh")
grep -F 'mount -o umask=0077 /dev/nvme0n1p1 /mnt/boot' <<< "$plan"
grep -F 'mkfs.ext4 -F /dev/nvme0n1p2' <<< "$plan"
[[ "$plan" != *sfdisk* && "$plan" != *mkfs.fat* ]]
echo "PASS disk plan validation, GPT partition identifiers and NVMe names"
