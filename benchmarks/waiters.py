"""Run via a minimal ninit VM test driver with --test-script. No guest changes."""
import json

machine.start()
machine.wait_for_unit("multi-user.target")
machine.wait_for_unit("dhcpcd.service")
machine.succeed("grep -qx ninit /proc/1/comm", "sleep 10")
# Use shell builtins while counting processes. Keep the kernel and user
# counts separate. A concurrent exit can make a status entry disappear.
lines = machine.succeed(r"""
kernel=0 users=0 unknown=0
for f in /proc/[0-9]*/status; do
    kind=
    while read -r key value; do
        if [[ $key == Kthread: ]]; then kind=$value; break; fi
    done 2>/dev/null < "$f"
    case $kind in
        0) users=$((users+1)) ;;
        1) kernel=$((kernel+1)) ;;
        *) unknown=$((unknown+1)) ;;
    esac
done
echo "$kernel $users $unknown"
# The .sv PID is the foreground process. Include its immediate children,
# excluding the supervisor itself and the separately daemonised DHCP client.
for atom in getty@tty{2..6} dhcpcd; do
    read -r up ready pid want supervisor phase < "/run/units/.sv/$atom" || exit 1
    [[ $up == 1 && $phase == run && $pid -gt 1 ]] || exit 1
    children=$(< "/proc/$pid/task/$pid/children")
    for p in "$pid" $children; do
        read -r name < "/proc/$p/comm" || exit 1
        pss=
        while read -r key value unit; do
            if [[ $key == Pss: ]]; then pss=$value; break; fi
        done < "/proc/$p/smaps_rollup"
        [[ -n $pss ]] || exit 1
        echo "$atom $name $pss"
    done
done
""").strip().splitlines()
kernel, users, unknown = map(int, lines[0].split())
waiters = {}
for row in lines[1:]:
    atom, name, pss = row.split()
    waiters.setdefault(atom, []).append([name, int(pss)])
assert len(waiters) == 6 and kernel > 0 and users > 0
print("NIXITH_WAITERS", json.dumps({
    "kernel": kernel, "users": users, "unknown": unknown, "waiters": waiters,
}))
machine.shutdown()
