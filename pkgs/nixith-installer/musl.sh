# Sourced by install.sh. Validate before the first destructive disk step.
musl_preflight() {
    local payload=$1 hash file
    [[ $NI_MODE == erase && $NI_FIRMWARE == efi && $NI_FS == ext4 && $NI_ENCRYPT == 0 ]] ||
        fail "musl requires automatic UEFI partitioning with plain ext4"
    [[ -z $NI_PROFILE && $NI_DESKTOP == none && $NI_AUTOLOGIN == 0 && $NI_CHANNEL == stable ]] ||
        fail "musl requires the bundled console profile"
    [[ $NI_USER =~ ^[a-z_][a-z0-9_-]{0,30}$ && $NI_USER != root && $NI_USER != nobody && $NI_USER != tty ]] ||
        fail "Invalid musl account"
    [[ $NI_HOST =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail "Invalid hostname"
    for file in rootfs/init esp/vmlinuz esp/initrd esp/EFI/BOOT/BOOTX64.EFI; do
        [[ -s $payload/$file ]] || fail "Missing musl payload: $file"
    done
    if [[ $NI_DRY != 1 ]]; then
        for hash in "$NI_ROOT_HASH" "$NI_USER_HASH"; do
            [[ $hash =~ ^\$6\$[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$ ]] ||
                fail "BusyBox requires SHA-512 crypt account hashes"
        done
    fi
}

# The caller has just created both filesystems. Keep secrets out of the
# immutable store and out of the initramfs on the EFI partition.
musl_deploy() {
    local payload=$1 dest=$2 uuid=$3
    [[ $uuid =~ ^[a-fA-F0-9-]{36}$ ]] || fail "Missing ext4 UUID"
    cp -a "$payload/rootfs/." "$dest/"
    chmod 755 "$dest" "$dest/etc" "$dest/home" "$dest/var" "$dest/var/log" "$dest/var/lib"
    chmod 1777 "$dest/tmp" "$dest/var/tmp"
    chmod 700 "$dest/root"
    install -d -m 700 -o 1000 -g 1000 "$dest/home/$NI_USER"
    chmod 644 "$dest/etc/"{passwd,group,hosts,hostname,resolv.conf}
    local fullname=${NI_FULLNAME:-}
    fullname=${fullname//[:[:cntrl:]]/ }
    printf '%s:x:1000:1000:%s:/home/%s:/bin/ash\n' "$NI_USER" "$fullname" "$NI_USER" >> "$dest/etc/passwd"
    printf '%s:x:1000:\n' "$NI_USER" >> "$dest/etc/group"
    chmod 600 "$dest/etc/shadow"
    printf '%s:%s:0:0:99999:7:::\n' root "$NI_ROOT_HASH" nobody '!' "$NI_USER" "$NI_USER_HASH" > "$dest/etc/shadow"
    printf '%s\n' "$NI_HOST" > "$dest/etc/hostname"
    printf '127.0.0.1 localhost %s\n::1 localhost\n' "$NI_HOST" > "$dest/etc/hosts"
    touch "$dest/etc/nixith-installed"
    cp -r "$payload/esp/." "$dest/boot/"
    cat > "$dest/boot/limine.conf" <<CONF
timeout: 3
serial: yes

/NixithOS musl + BusyBox
    protocol: linux
    kernel_path: boot():///vmlinuz
    module_path: boot():///initrd
    cmdline: console=tty0 console=ttyS0,115200 rdinit=/init root=UUID=$uuid rootfstype=ext4
CONF
}
