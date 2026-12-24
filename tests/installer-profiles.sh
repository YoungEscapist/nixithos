#!/usr/bin/env bash
# Test the packaged backend in dry mode, including rejection before disk steps.
set -euo pipefail
backend=$1/libexec/nixith-installer
export NI_PINS="$1/share/nixith-installer/pins" NI_DRY=1 NI_DISK=/dev/example NI_DESKTOP=iwc-caelestia
test -r "$backend/profiles/rednix/groups.nix"
test -r "$backend/profiles/cybersecurity/catalog.nix"
test -r "$backend/profiles/cybersecurity/packages.nix"
for name in developer gaming rednix cybersecurity; do
    test -r "$backend/profiles/$name/default.nix"
    plan=$(NI_PROFILE="$name" bash "$backend/install.sh")
    grep -F "./profiles/$name" <<< "$plan"
    grep -F 'nixithos.desktop.iwc-caelestia.enable = true;' <<< "$plan"
    grep -F '::done' <<< "$plan"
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
for name in "" developer rednix; do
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

for setting in NI_USERSPACE=other NI_MODE=manual NI_ENCRYPT=1 NI_FS=btrfs NI_FIRMWARE=bios NI_PROFILE=gaming NI_PROFILE=rednix NI_PROFILE=cybersecurity NI_USER=root; do
    if output=$(env NI_USERSPACE=musl NI_DESKTOP=none "$setting" bash "$backend/install.sh"); then
        echo "Unexpected musl success for $setting" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
