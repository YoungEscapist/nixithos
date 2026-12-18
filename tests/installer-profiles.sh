#!/usr/bin/env bash
# Test the packaged backend in dry mode, including rejection before disk steps.
set -euo pipefail
backend=$1/libexec/nixith-installer
export NI_PINS="$1/share/nixith-installer/pins" NI_DRY=1 NI_DISK=/dev/example NI_DESKTOP=iwc-caelestia
for name in developer gaming; do
    test -r "$backend/profiles/$name/default.nix"
    plan=$(NI_PROFILE="$name" bash "$backend/install.sh")
    grep -F "./profiles/$name" <<< "$plan"
    grep -F 'nixithos.desktop.iwc-caelestia.enable = true;' <<< "$plan"
    grep -F '::done' <<< "$plan"
done
for name in missing ../developer 'delete/file' UPPER; do
    if output=$(NI_PROFILE="$name" bash "$backend/install.sh"); then
        echo "Unexpected success for $name" >&2
        exit 1
    fi
    [[ "$output" == ::fail* && "$output" != *::step* ]]
done
echo "PASS profiles, IWC + Caelestia and early rejection of invalid names"
