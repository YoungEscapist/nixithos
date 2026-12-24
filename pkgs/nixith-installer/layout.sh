# Sourced by install.sh for glibc's in-memory disk editor. Validate the
# complete plan before creating a table or formatting the first partition.
declare -A devices=() actions=() expected=()
declare -a table=()
esp_guid=c12a7328-f81f-11d2-ba4b-00a0c93ec93b

layout_idle() {
    local node=$1 mounts holders
    [[ -b $node && ! -L $node && $(lsblk -dnro RO -- "$node") == 0 ]] ||
        fail "$node is missing or read-only"
    mounts=$(lsblk -dnro MOUNTPOINTS -- "$node") || fail "Cannot inspect $node"
    holders=$(ls -A "/sys/class/block/${node##*/}/holders") || fail "Cannot inspect users of $node"
    if [[ -n $mounts || -n $holders ]]; then
        fail "$node is mounted or in use"
    fi
}

layout_check_part() {
    local node=$1 bytes=$2
    layout_idle "$node"
    [[ $(lsblk -dnro TYPE -- "$node") == part &&
       $(lsblk -dnro PKNAME -- "$node") == "${NI_DISK##*/}" &&
       $(blockdev --getsize64 "$node") == "$bytes" ]] ||
        fail "Partition changed: $node"
}

layout_existing() {
    local role=$1 node=$2 uuid=$3 guid fs actual
    layout_check_part "$node" "${expected[$role]}"
    actual=$(lsblk -dnro PARTUUID -- "$node") || fail "Cannot read PARTUUID"
    [[ ${actual,,} == "${uuid,,}" ]] || fail "Partition changed: $node"
    guid=$(lsblk -dnro PARTTYPE -- "$node") || fail "Cannot read partition type"
    [[ -n $guid ]] || fail "Missing partition type for $node"
    if [[ $role == boot ]]; then
        [[ ${guid,,} == "$esp_guid" && $(blkid -p -s TYPE -o value "$node") == vfat ]] ||
            fail "$node is not a FAT EFI system partition"
    else
        [[ ${guid,,} != "$esp_guid" ]] || fail "Cannot format an EFI partition"
        if [[ ${actions[$role]} == keep ]]; then
            fs=$(blkid -p -s TYPE -o value "$node") || fail "Cannot read $node"
            [[ $fs == ext4 || $fs == btrfs ]] || fail "Unsupported /home file system"
        fi
    fi
}

layout_validate() {
    local row role action n id bytes cost type entries child
    local -a rows
    local -A assigned=()
    local guid='[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}'
    [[ $NI_DISK =~ ^/dev/[a-zA-Z0-9_-]+$ && $NI_DISK_BYTES =~ ^[1-9][0-9]{0,17}$ ]] ||
        fail "Invalid disk or capacity"
    [[ $NI_LAYOUT =~ ^[a-zA-Z0-9:-]+(,[a-zA-Z0-9:-]+){0,4}$ ]] ||
        fail "Invalid partition plan"
    if [[ $NI_DRY != 1 ]]; then
        layout_idle "$NI_DISK"
        [[ $(lsblk -dnro TYPE -- "$NI_DISK") == disk &&
           $(blockdev --getsize64 "$NI_DISK") == "$NI_DISK_BYTES" ]] ||
            fail "Disk changed: $NI_DISK"
        [[ ! -L $root ]] || fail "$root must not be a symbolic link"
        if mountpoint -q "$root" || grep -q " $root/" /proc/self/mountinfo; then
            fail "Unmount $root and its subdirectories first"
        fi
    fi
    if [[ $NI_MODE == split ]]; then
        # Reserve 1 MiB at each end for GPT and alignment.
        cost=2
        table=("label: gpt")
        if [[ $NI_FIRMWARE == efi ]]; then
            table+=("size=1024MiB, type=uefi, name=boot")
            devices[boot]=$(part "$NI_DISK" 1)
            actions[boot]=fat
            expected[boot]=$((1024 * 1048576))
            cost=$((cost + 1024))
        else
            table+=("size=1MiB, type=21686148-6449-6E6F-744E-656564454649, name=bios")
            cost=$((cost + 1))
        fi
        if [[ $NI_DRY != 1 ]]; then
            entries=$(lsblk -npro NAME -- "$NI_DISK") || fail "Cannot inspect disk"
            while read -r child; do
                [[ $child == "$NI_DISK" ]] || layout_idle "$child"
            done <<< "$entries"
        fi
    else
        [[ $NI_FIRMWARE == efi ]] || fail "Existing partitions require UEFI"
        [[ $NI_DRY == 1 || $(lsblk -dnro PTTYPE -- "$NI_DISK") == gpt ]] ||
            fail "Existing partitions require GPT"
    fi

    IFS=, read -ra rows <<< "$NI_LAYOUT"
    for row in "${rows[@]}"; do
        IFS=: read -r role action n id bytes <<< "$row"
        case "$role:$action" in
            root:ext4|root:btrfs|home:ext4|home:btrfs|nix:ext4|nix:btrfs|swap:swap) ;;
            boot:keep|home:keep) [[ $NI_MODE == existing ]] || fail "Cannot keep on a new table" ;;
            *) fail "Invalid partition action" ;;
        esac
        [[ -z ${devices[$role]:-} ]] || fail "Duplicate mount point: $role"
        actions[$role]=$action
        if [[ $NI_MODE == split ]]; then
            [[ $row == "$role:$action:$n" && $n =~ ^[1-9][0-9]{0,11}$ ]] ||
                fail "Invalid partition size"
            cost=$((cost + n))
            (( cost <= NI_DISK_BYTES / 1048576 )) || fail "Partitions exceed disk capacity"
            bytes=$((n * 1048576))
            type=linux
            if [[ $role == swap ]]; then type=swap; fi
            devices[$role]=$(part "$NI_DISK" "${#table[@]}")
            table+=("size=${n}MiB, type=$type, name=$role")
        else
            [[ $n =~ ^[1-9][0-9]{0,2}$ && $n -le 128 && $id =~ ^$guid$ && $bytes =~ ^[1-9][0-9]{0,17}$ &&
               $bytes -le $NI_DISK_BYTES ]] || fail "Invalid partition identity"
            [[ -z ${assigned[$n]:-} && -z ${assigned[${id,,}]:-} ]] || fail "Duplicate partition"
            assigned[$n]=1
            assigned[${id,,}]=1
            devices[$role]=$(part "$NI_DISK" "$n")
        fi
        expected[$role]=$bytes
        [[ $role != root || $bytes -ge $((2048 * 1048576)) ]] || fail "Root needs at least 2 GiB"
        [[ $role == boot || $bytes -ge $((64 * 1048576)) ]] || fail "Partition needs at least 64 MiB"
        [[ $action != btrfs || $bytes -ge $((128 * 1048576)) ]] || fail "Btrfs needs at least 128 MiB"
        if [[ $NI_MODE == existing && $NI_DRY != 1 ]]; then
            layout_existing "$role" "${devices[$role]}" "$id"
        fi
    done
    [[ -n ${devices[root]:-} ]] || fail "Missing root partition"
    [[ $NI_FIRMWARE != efi || -n ${devices[boot]:-} ]] || fail "Missing EFI partition"
}

layout_prepare() {
    local role device
    if [[ $NI_MODE == split ]]; then
        printf '%s\n' "\$ sfdisk $NI_DISK" "${table[@]}"
        if [[ $NI_DRY != 1 ]]; then
            printf '%s\n' "${table[@]}" | sfdisk --wipe always --wipe-partitions always "$NI_DISK"
        fi
        run partprobe "$NI_DISK"
        run udevadm settle
        if [[ $NI_DRY != 1 ]]; then
            for role in "${!devices[@]}"; do
                layout_check_part "${devices[$role]}" "${expected[$role]}"
            done
        fi
    fi
    step 2 "Creating file systems"
    for role in boot root home nix swap; do
        device=${devices[$role]:-}
        [[ -n $device ]] || continue
        # Clearing old signatures is confined to explicitly selected
        # partitions. A stale superblock must never pick the mount type.
        if [[ $NI_MODE == existing && ${actions[$role]} != keep ]]; then
            run wipefs --all "$device"
        fi
        case ${actions[$role]} in
            fat) run mkfs.fat -F 32 -n BOOT "$device" ;;
            ext4) run mkfs.ext4 -F "$device" ;;
            btrfs) run mkfs.btrfs -f "$device" ;;
            keep) echo "Preserving $device for /$role" ;;
            swap)
                run mkswap "$device"
                if [[ $NI_DRY == 1 ]]; then
                    swap_uuid=00000000-0000-4000-8000-000000000001
                else
                    swap_uuid=$(blkid -p -s UUID -o value "$device") || fail "Missing swap UUID"
                    [[ $swap_uuid =~ ^[a-fA-F0-9-]{36}$ ]] || fail "Invalid swap UUID"
                fi
                ;;
        esac
    done
    run udevadm settle
    run mkdir -p "$root"
    run mount -t "${actions[root]}" "${devices[root]}" "$root"
    for role in home nix boot; do
        device=${devices[$role]:-}
        [[ -n $device ]] || continue
        run mkdir -p "$root/$role"
        if [[ $role == boot ]]; then
            run mount -o umask=0077 "$device" "$root/boot"
        elif [[ ${actions[$role]} == keep ]]; then
            run mount "$device" "$root/$role"
        else
            run mount -t "${actions[$role]}" "$device" "$root/$role"
        fi
    done
}
