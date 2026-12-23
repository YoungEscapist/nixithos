#!/usr/bin/env bash
# Run in a test guest before timing two installed systemctl clients.
set -euo pipefail
export LC_ALL=C
before=$1 after=$2
dir=$(mktemp -d)
trap 'rm -rf -- "$dir"' EXIT
runs=0
compare() {
  local a=0 b=0
  "$before" "$@" > "$dir/ref" 2> "$dir/ref.err" || a=$?
  "$after" "$@" > "$dir/got" 2> "$dir/got.err" || b=$?
  if [[ $a != "$b" ]] || ! cmp -s "$dir/ref" "$dir/got" || ! cmp -s "$dir/ref.err" "$dir/got.err"; then
    echo "$* differs: $a vs $b"
    diff -u "$dir/ref" "$dir/got" || :
    diff -u "$dir/ref.err" "$dir/got.err" || :
    exit 1
  fi
  runs=$((runs+1))
}
for unit in multi-user.target dbus.service dhcpcd.service default.target fstrim.timer \
            nix-daemon.socket systemd-modules-load.service no-such-unit.service; do
  for prop in ActiveState SubState MainPID ExecMainPID Id Names LoadState Description Result UnitFileState FragmentPath; do
    compare --no-pager show "$unit" --property="$prop"
  done
  compare show -p MainPID --value "$unit"
  compare show -P ActiveState "$unit"
  compare show -p ActiveState,SubState "$unit"
  compare is-active "$unit"
  compare -q is-failed "$unit"
  compare is-active --quiet "$unit"
  compare is-enabled "$unit"
done
compare show -p ActiveState dbus multi-user.target
compare is-active dbus multi-user.target
compare show dbus.service
compare show systemd-modules-load.service
compare list-units --all
compare list-units --type=service --state=active
compare list-unit-files
compare --user is-active dbus.service
compare cat dbus
compare is-system-running
compare is-active
compare is-enabled
compare is-failed
compare is-active dbus no-such-unit.service
compare is-failed -q dbus no-such-unit.service
compare is-enabled dbus no-such-unit.service
compare --user is-enabled dbus.service
compare show --property=ActiveState dbus
compare show -p ActiveState --value no-such-unit.service
compare show -P SubState dbus
compare show -P Id dbus
compare show -p Names dbus
compare show -P LoadState default.target
compare show -P ExecMainPID dbus
compare list-unit-files --no-legend --type=service
compare list-unit-files --no-legend --type=timer
compare list-units --no-legend --failed
echo "NIXITH_IDENTICAL $runs"
