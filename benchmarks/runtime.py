"""Measure guest readiness and idle processes with the minimal test driver."""
from datetime import datetime, timezone
import json
import re

machine.start()
machine.wait_for_unit("multi-user.target")
probe = float(machine.succeed("read -r up _ < /proc/uptime && echo $up").strip())
machine.succeed(
    "ip -o -4 addr show dev eth0 scope global | grep -q ' inet ' && "
    "ip -4 route show default dev eth0 | grep -q '^default '",
    "grep -qx @init@ /proc/1/comm",
)
network = "@network@"
if network == "dhcp":
    machine.succeed("systemctl is-active --quiet dhcpcd.service")
else:
    machine.fail("systemctl is-active --quiet dhcpcd.service")
    machine.succeed(
        "ip -o -4 addr show dev eth0 | grep -q ' inet 10.0.2.15/24 '",
        "ip -4 route show default dev eth0 | grep -q '^default via 10.0.2.2 '",
    )
# One shell stays in the guest for the idle window. Its own sleep counts
# as a fork. Sample memory before reading the PSS of individual processes.
records = machine.succeed(r"""
counters() {
    local k value up
    read -r up _ < /proc/uptime
    echo "$1 $up $EPOCHREALTIME"
    while read -r k value; do
        case $k in
            processes|ctxt) echo "$1-$k $value" ;;
        esac
    done < /proc/stat
}
sleep 2
counters start
sleep 10
counters end
while read -r key value _; do
    case $key in MemTotal:|MemAvailable:) echo "$key $value" ;; esac
done < /proc/meminfo
users=0 kernel=0 unknown=0
for f in /proc/[0-9]*/status; do
    kind=
    while read -r k v; do
        if [[ $k == Kthread: ]]; then kind=$v; break; fi
    done 2>/dev/null < "$f"
    case $kind in
        0) users=$((users+1)) ;;
        1) kernel=$((kernel+1)) ;;
        *) unknown=$((unknown+1)) ;;
    esac
done
echo "counts $users $kernel $unknown"
for atom in user-managers device-watch nix-daemon.socket-activate; do
    if [[ -r /run/units/.sv/$atom ]]; then
        read -r up ready pid want supervisor phase < "/run/units/.sv/$atom" || exit 1
        [[ $up == 1 && $phase == run ]] || exit 1
    else
        pid=$(dinitctl -p /run/dinitctl status "$atom" | awk '/Process ID:/ {print $3}')
    fi
    [[ $pid -gt 1 ]] || exit 1
    children=$(< "/proc/$pid/task/$pid/children")
    for p in "$pid" $children; do
        read -r comm < "/proc/$p/comm" || continue
        while read -r key value _; do
            if [[ $key == Pss: ]]; then echo "pss $atom $comm $value"; break; fi
        done 2>/dev/null < "/proc/$p/smaps_rollup"
    done
done
units=(sysinit.target basic.target network-addresses-eth1.service multi-user.target)
if [[ @network@ == dhcp ]]; then units+=(dhcpcd.service); fi
for unit in "${units[@]}"; do
    while read -r date time message; do
        echo "event $unit $date $time $message"
    done < "/run/units/$unit/journal" || exit 1
done
""")
values = {}
groups = {}
events = {}
for line in records.splitlines():
    key, *fields = line.split()
    if key == "pss":
        atom, name, size = fields
        groups.setdefault(atom, []).append([name, int(size)])
    elif key == "event":
        unit, day, stamp, action, *_ = fields
        ts = datetime.fromisoformat(f"{day}T{stamp}").replace(tzinfo=timezone.utc)
        events.setdefault((unit, action), []).append(ts.timestamp())
    else:
        values[key] = fields
assert len(groups) == 3, groups
users, kernel, unknown = map(int, values["counts"])
assert users and kernel and not unknown
up, realtime = map(float, values["end"])
# The virtual RTC can step CLOCK_REALTIME during coldplug. Only convert
# events after udev-settle, when that initial clock correction is over.
origin = realtime - up


def moment(unit, action="Reached"):
    return round(events[unit, action][0] - origin, 3)


boot_msg = machine.succeed("dmesg --color=never | grep -F 'booting system configuration ' | head -n1")
match = re.search(r"\[\s*([0-9.]+)\]", boot_msg)
assert match is not None, boot_msg
stage2 = float(match[1])
record = {
    "stage2_s": stage2,
    "probe_s": probe,
    "sysinit_s": moment("sysinit.target"),
    "basic_s": moment("basic.target"),
    "target_s": moment("multi-user.target"),
    "eth1_starts": len(events["network-addresses-eth1.service", "Starting"]),
    "idle_s": round(up - float(values["start"][0]), 2),
    "forks": int(values["start-processes"][0]),
    "idle_forks": int(values["end-processes"][0]) - int(values["start-processes"][0]),
    "idle_switches": int(values["end-ctxt"][0]) - int(values["start-ctxt"][0]),
    "used_kib": int(values["MemTotal:"][0]) - int(values["MemAvailable:"][0]),
    "users": users,
    "kernel": kernel,
    "selected_pss_kib": sum(size for group in groups.values() for _, size in group),
    "processes": groups,
}
if network == "dhcp":
    record["dhcp_start_s"] = moment("dhcpcd.service", "Starting")
    record["dhcp_ready_s"] = moment("dhcpcd.service", "Started")
    record["dhcp_wait_s"] = round(record["dhcp_ready_s"] - record["dhcp_start_s"], 3)
    record["stage2_to_dhcp_s"] = round(record["dhcp_start_s"] - stage2, 3)
record["stage2_to_target_s"] = round(record["target_s"] - stage2, 3)
assert 0 < stage2 < record["sysinit_s"] <= record["target_s"] <= probe + 0.02, record
print("NIXITH_RUNTIME", json.dumps(record, sort_keys=True))
machine.shutdown()
