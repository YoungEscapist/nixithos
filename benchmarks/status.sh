#!/usr/bin/env bash
# Compare two installed systemctl clients in the same running guest.
# Each client should use its matching ninitctl at the compiled-in location.
set -euo pipefail
export LC_ALL=C
if [[ $# != 2 ]]; then
  echo "usage: $0 BEFORE/systemctl AFTER/systemctl" >&2
  exit 2
fi
before=$1 after=$2
for cmd in "$before" "$after"; do
  "$cmd" is-active -q multi-user.target
  "$cmd" is-active -q dbus.service
done

sample() {
  local cmd=$1 label=$2 start stop i
  shift 2
  start=$EPOCHREALTIME
  for ((i=0; i<10; i++)); do "$cmd" "$@" >/dev/null; done
  stop=$EPOCHREALTIME
  printf 'NIXITH_QUERY %s %s %s %s\n' "$trial" "$label" "$version" "$(( ${stop/./} - ${start/./} ))"
}

for trial in {1..6}; do
  order=(before after)
  if (( trial % 2 == 0 )); then order=(after before); fi
  for version in "${order[@]}"; do
    cmd=${!version}
    sample "$cmd" target --no-pager show multi-user.target --property=ActiveState
    sample "$cmd" service --no-pager show dbus.service --property=ActiveState
    sample "$cmd" pid show -p MainPID --value dbus.service
    sample "$cmd" quiet is-active -q dbus.service
    # Whole listings are slower. Measure one invocation per sample.
    for verb in list-units list-unit-files; do
      start=$EPOCHREALTIME
      "$cmd" "$verb" --all >/dev/null
      stop=$EPOCHREALTIME
      printf 'NIXITH_LIST %s %s %s %s\n' "$trial" "$verb" "$version" "$(( ${stop/./} - ${start/./} ))"
    done
  done
done
