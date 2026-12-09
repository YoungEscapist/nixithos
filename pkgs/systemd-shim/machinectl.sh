#!@shell@
# The subset used by nixos-container. Find the guest PID 1 below the nspawn
# service's main process without registering the machine with a host daemon.
PATH=@path@:$PATH
set -u

action=${1-}
shift || exit 1
[[ ${1-} != -- ]] || shift
name=${1-}
[[ $name =~ ^[a-zA-Z0-9][a-zA-Z0-9-]*$ ]] || exit 1
unit=container@$name.service
manager=${0%/*}/systemctl

leader() {
  local parent pid line nspids
  local children=()
  parent=$("$manager" show -p MainPID --value "$unit") || return 1
  [[ $parent =~ ^[1-9][0-9]*$ ]] || return 1
  read -ra children < "/proc/$parent/task/$parent/children" || :
  for pid in "${children[@]}"; do
    while IFS= read -r line; do
      [[ $line == NSpid:* ]] || continue
      read -ra nspids <<< "${line#NSpid:}"
      if (( ${#nspids[@]} > 1 )) && [[ ${nspids[-1]} == 1 ]]; then
        printf '%s\n' "$pid"
        return 0
      fi
    done < "/proc/$pid/status" 2>/dev/null
  done
  return 1
}

case $action in
  show)
    [[ ${2-} == -p && ${3-} == Leader ]] || exit 1
    pid=$(leader) || exit 1
    printf 'Leader=%s\n' "$pid" ;;
  terminate)
    leader >/dev/null || exit 1
    exec "$manager" stop "$unit" ;;
  login)
    pid=$(leader) || exit 1
    exec nsenter --all --target "$pid" -- /run/current-system/sw/bin/login ;;
  *) exit 1 ;;
esac
