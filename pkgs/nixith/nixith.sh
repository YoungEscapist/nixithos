#!@shell@
# nixith: builds and switches NixithOS systems, the whole configuration or
# only parts of it; and the other tools of the system under one name.  See
# `nixith help` and ../../lib/nixith.nix.
set -euo pipefail

export PATH=@path@:$PATH
tree=@tree@
nixpkgs=@nixpkgs@
services_tui=@services@/bin/nixith-services
s6_svstat=@s6svstat@
s6_rc=@s6rc@
dinitctl=@dinitctl@
rcctl=@rcctl@
openrcctl=@openrcctl@
finitctl=@finitctl@
profiles=/nix/var/nix/profiles
ssh_keygen=@sshKeygen@

die() {
    echo "nixith: $*" >&2
    exit 1
}
say() { echo "$*" >&2; }

usage() {
    cat << 'EOF'
Usage: nixith <command> [options]

Building the system:
  update            update NixithOS from a release (see nixith update --help)
  switch            build it, make it the boot default and switch to it
  boot              build it and make it the boot default
  test              build it and switch to it, not for the next boot
  build             build it (./result)
  dry-build         show what would be built
  dry-activate      build it and show what switching would do
  diff              build it and show what switching would do, in the words of
                    the units: which are stopped, restarted, reloaded or
                    started, and why; and the packages that change.  Changes
                    nothing (as root, to see the running units).
                    --rollback: what the previous generation would do;
                    --system PATH: a built system instead of building one;
                    --full: all the package lines
  preview           try the configuration in an offline, disposable QEMU VM
                    (no sudo, see nixith preview --help)
  build-vm          a script that boots it in QEMU (./result/bin/run-*-vm)
  rollback          switch back to the previous generation

  --only PATH       build only this part of the configuration: an option or
                    a group of them (services.nginx, environment.systemPackages,
                    users.users).  Repeatable, or comma separated.  Everything
                    else stays as in the running system.
  --flake REF[#NAME]  a flake (nixithConfigurations.NAME, or
                    nixosConfigurations.NAME), NAME = host name by default
  --file FILE       the configuration (default /etc/nixith/configuration.nix)
  --install-bootloader, --profile-name NAME, --specialisation NAME,
  --upgrade (update the channels first)
  Nix's options are passed on: -I, -j, --cores, --option, --show-trace,
  --keep-going, --fallback, -v, -L...

The running system:
  why UNIT          why the unit runs or not: the chain from the default target
                    that pulls it in, its state, how it ended (status or
                    signal), what the service manager says, the end of its log
  services          a console list of the units: filter (/), Enter for status
                    and log, s start, x stop, r restart (as root, to change)
  graph             export dependencies of active or saved units as DOT, JSON or text
  For system health and generation comparisons, run nixtui.

The rest:
  manual [en|ru]    open the offline NixithOS handbook
  parts             what the running system was built from, part by part
  channel           inspect or select Nixpkgs pins and verify signed feeds
  package           build or try packages with temporary source and input changes
  time-machine      replay a generation or use a historical Nixpkgs pin
  bootstrap         inspect or build the pinned compiler bootstrap chain
  generations       the generations of the system
  snapshots         the btrfs snapshots taken before each switch
                    (nixithos.snapshots): list, delete ID..., create, prune
  boot-status       the boot assessment: what is on trial, what was rolled
                    back (--ack forgets a rollback)
  install           install the configuration in /mnt (nixos-install; --root DIR)
  generate-config   write configuration.nix and hardware-configuration.nix
                    to /etc/nixith (--root DIR, --dir DIR, --show-hardware-config)
  enter             a shell in the installed system (--root DIR)
  option NAME       the value of an option of the configuration
  version           the version of the running system (--json, --revision)
  edit              open the configuration in $EDITOR
EOF
}

# The configuration file: /etc/nixith/configuration.nix, or that of a system
# installed before the rename.
config_file() {
    local root=${1:-}
    if [ -n "${NIXITH_CONFIG:-}" ]; then
        echo "$NIXITH_CONFIG"
    elif [ -e "$root/etc/nixith/configuration.nix" ] || [ ! -e "$root/etc/nixos/configuration.nix" ]; then
        echo "$root/etc/nixith/configuration.nix"
    else
        echo "$root/etc/nixos/configuration.nix"
    fi
}

# The nixpkgs a configuration is built with, as a Nix expression: the
# revision named in nixpkgs.json next to the configuration (lib/pin.nix), or
# without one the nixpkgs this system was built with.
nixpkgs_of() {
    local pin
    pin=$(dirname "$1")/nixpkgs.json
    if [ -e "$pin" ]; then
        jq -e '.rev and .sha256' "$pin" > /dev/null || die "$pin does not name a revision of nixpkgs (rev, sha256)"
        echo "import $tree/lib/pin.nix $(realpath "$pin")"
    else
        echo "$nixpkgs"
    fi
}

# nixith channel: which nixpkgs, and changing it
channel() {
    local dir pin
    dir=$(dirname "$(config_file)")
    pin=$dir/nixpkgs.json
    describe() {
        jq -r '"\(.branch // "nixpkgs") \(.release // "") (\(.rev[0:12]))" | gsub("  "; " ")' "$1"
    }
    case ${1:-} in
        "")
            if [ -e "$pin" ]; then
                echo "$(describe "$pin"), from $pin"
            else
                echo "the nixpkgs of the running system: $(cat "$nixpkgs/.version" 2> /dev/null || echo '?') ($(cut -c1-12 "$nixpkgs/.git-revision" 2> /dev/null || basename "$nixpkgs"))"
            fi
            echo "  stable:   $(describe "$tree/lib/nixpkgs.json")"
            echo "  unstable: $(describe "$tree/lib/nixpkgs-unstable.json")"
            ;;
        stable | unstable)
            [ "$(id -u)" = 0 ] || [ -w "$dir" ] || die "channel $1 writes $pin: run it as root (sudo nixith channel $1)"
            local from=$tree/lib/nixpkgs.json
            [ "$1" = stable ] || from=$tree/lib/nixpkgs-unstable.json
            install -m 0644 "$from" "$pin"
            say "$pin: $(describe "$pin")"
            say "The next build uses it.  A change of release is best booted into: sudo nixith boot, then reboot."
            ;;
        trust | update | verify | log | list | export | use)
            signed_channel "$@" ;;
        --help | -h)
            cat <<'HELP'
Usage: nixith channel [stable|unstable]
       nixith channel trust NAME URL INTRO_COMMIT ALLOWED_SIGNERS
       nixith channel update|verify|log NAME
       nixith channel export|use NAME [COMMIT]
       nixith channel list
HELP
            ;;
        *) die "unknown channel action: $1 (see nixith channel --help)" ;;
    esac
}

# the flake to build by default: /etc/nixith/flake.nix, if there is one
default_flake() {
    local root=${1:-}
    if [ -z "${NIXITH_CONFIG:-}" ] && [ -e "$root/etc/nixith/flake.nix" ]; then
        echo "$root/etc/nixith"
    fi
}

# The boot assessment (nixithos.bootAssessment) of the running system: a
# generation that did not boot and was rolled back, one that is on trial.
boot_note() {
    if command -v nixith-boot-assess > /dev/null 2>&1; then
        nixith-boot-assess note || true
    fi
}

host_name() {
    local h
    h=$(cat /proc/sys/kernel/hostname 2> /dev/null || true)
    echo "${h:-nixith}"
}

# A flake reference as lib/nixith.nix takes it: with the name of the system
# (the host name by default), and a local directory as an absolute path:
flake_ref() {
    local ref=${1%%#*} name
    case $1 in
        *'#'*) name=${1#*#} ;;
        *) name=$(host_name) ;;
    esac
    case $ref in
        *:*) ;;
        *)
            # path: takes a URL, including when a local path has spaces or %.
            ref=$(realpath -- "$ref" | jq -Rr '@uri | gsub("%2F"; "/")') || return 1
            ref="path:$ref"
            ;;
    esac
    echo "$ref#$name"
}

# Restrict preview to configuration selection and build options. In particular
# it must never update a channel, select a profile, or invoke a switch action.
preview_system() (
    local headless=false memory=4096 cpus=2 login="" work source_kind=""
    local build_args=()
    while (( $# )); do
        case $1 in
            --file | -f | --no-flake)
                [[ $source_kind != flake ]] || die "choose either --file or --flake"
                source_kind=file ;;
            --flake | --flake=*)
                [[ $source_kind != file ]] || die "choose either --file or --flake"
                source_kind=flake ;;
        esac
        case $1 in
            -h | --help)
                cat <<'HELP'
Usage: nixith preview [--file FILE | --flake REF[#NAME]] [--only PATH]
                      [--headless] [--memory MiB] [--cpus N] [--user NAME]

Boot a trusted NixithOS configuration in a disposable x86_64 QEMU VM.
Run as a regular user. The guest has no network or host directory shares.
It boots the kernel directly and uses a temporary read-only store image.
The build uses the usual Nix store and may download dependencies.

  --headless    use the serial terminal (Ctrl+A then X to quit)
  --memory MiB  guest RAM in MiB (default 4096)
  --cpus N      virtual CPUs (default 2)
  --user NAME   auto-login as a normal user in the guest only

By default use the configured automatic login or the sole normal account.
Otherwise create a temporary nixith-preview account inside the VM.
Set TMPDIR to a filesystem with room for the guest's packages.
HELP
                return 0
                ;;
            --headless) headless=true; shift ;;
            --memory | --cpus | --user)
                [[ $# -ge 2 && -n $2 ]] || die "$1 needs a value"
                case $1 in
                    --memory) memory=$2 ;;
                    --cpus) cpus=$2 ;;
                    --user) login=$2 ;;
                esac
                shift 2
                ;;
            --file | -f | --flake | --only | -I | -j | --max-jobs | --cores)
                [[ $# -ge 2 && -n $2 ]] || die "$1 needs a value"
                build_args+=("$1" "$2")
                shift 2
                ;;
            --flake= | --only=) die "$1 needs a value" ;;
            --flake=* | --only=* | --no-flake | --show-trace | --keep-going | --fallback | -v | -L)
                build_args+=("$1")
                shift
                ;;
            *) die "unsupported preview option $1 (see nixith preview --help)" ;;
        esac
    done
    [[ $memory =~ ^[1-9][0-9]*$ ]] || die "--memory needs a positive number of MiB"
    [[ $cpus =~ ^[1-9][0-9]*$ ]] || die "--cpus needs a positive number"
    (( EUID != 0 )) || die "run nixith preview as your normal user, without sudo"
    if [[ $headless == false && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
        die "no graphical session found, use nixith preview --headless"
    fi
    umask 077
    work=$(mktemp -d -t nixith-preview.XXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    build_system preview "${build_args[@]}"
)

build_system() {
    local action=$1
    shift
    local only=() file="" flake="" profile=system specialisation=""
    local installBootloader="" upgrade="" rollback="" prebuilt="" full=""
    local nixArgs=()
    while [ $# -gt 0 ]; do
        case $1 in
            --only)
                [ $# -ge 2 ] || die "--only wants an option path"
                only+=("$2")
                shift 2
                ;;
            --only=*)
                only+=("${1#--only=}")
                shift
                ;;
            --flake)
                [ $# -ge 2 ] || die "--flake wants a flake"
                flake=$2
                shift 2
                ;;
            --flake=*)
                flake=${1#--flake=}
                shift
                ;;
            --no-flake)
                flake=-
                shift
                ;;
            --file | -f)
                file=$2
                shift 2
                ;;
            --profile-name | -p)
                profile=system-profiles/$2
                shift 2
                ;;
            --specialisation | -c)
                specialisation=$2
                shift 2
                ;;
            --install-bootloader)
                installBootloader=1
                shift
                ;;
            --upgrade | --upgrade-all)
                upgrade=1
                shift
                ;;
            --rollback)
                rollback=1
                shift
                ;;
            --system)
                [ "$action" = diff ] || die "--system goes with diff"
                [ $# -ge 2 ] || die "--system wants a built system"
                prebuilt=$2
                shift 2
                ;;
            --full)
                full=1
                shift
                ;;
            --service | --service=*)
                die "there is no rollback of a single service, and not for want of trying: see 'There is no nixith rollback --service' in the README (nixith diff shows what a switch changes; nixith rollback goes back whole)"
                ;;
            --fast | --no-build-nix)
                shift
                ;;
            -I | -j | --max-jobs | --cores | --builders | --log-format | --store)
                nixArgs+=("$1" "$2")
                shift 2
                ;;
            --option | --arg | --argstr)
                nixArgs+=("$1" "$2" "$3")
                shift 3
                ;;
            -*)
                nixArgs+=("$1")
                shift
                ;;
            *)
                die "unexpected argument: $1 (see nixith help)"
                ;;
        esac
    done

    case $action in
        switch | boot | test | dry-activate | rollback)
            [ "$(id -u)" = 0 ] || die "$action changes the system: run it as root (sudo nixith $action)"
            ;;
    esac

    case $action in
        switch | boot | test) boot_note ;;
    esac

    local profilePath=$profiles/$profile
    [ "$profile" = system ] || mkdir -p "$profiles/system-profiles"

    if [ "$action" = rollback ]; then
        action=switch
        rollback=1
    fi

    local out
    if [ -n "$rollback" ]; then
        case $action in
            switch | boot)
                nix-env -p "$profilePath" --rollback
                out=$(readlink -f "$profilePath")
                ;;
            test | build | diff)
                local gen
                gen=$(nix-env -p "$profilePath" --list-generations | tail -2 | head -1 | awk '{print $1}')
                [ "$(nix-env -p "$profilePath" --list-generations | wc -l)" -ge 2 ] || gen=""
                [ -n "$gen" ] || die "there is no previous generation"
                out=$(readlink -f "$profilePath-$gen-link")
                ;;
            *) die "--rollback goes with switch, boot, test, build or diff" ;;
        esac
    elif [ -n "$prebuilt" ]; then
        [ -e "$prebuilt/bin/switch-to-configuration" ] || die "$prebuilt is not a system"
        out=$(readlink -f "$prebuilt")
    else
        if [ -n "$upgrade" ]; then
            [ "$(id -u)" = 0 ] || die "--upgrade updates root's channels: run as root"
            nix-channel --update
        fi

        if [ -z "$flake" ] && [ -z "$file" ]; then
            flake=$(default_flake)
        fi
        [ "$flake" = - ] && flake=""

        local args=(--arg tree "$tree")
        local what
        if [ -n "$flake" ]; then
            flake=$(flake_ref "$flake")
            args+=(--argstr flake "$flake" --arg nixpkgs "$nixpkgs")
            what="the flake $flake"
            nixArgs+=(--extra-experimental-features "nix-command flakes")
        else
            [ -n "$file" ] || file=$(config_file)
            [ -e "$file" ] || die "no configuration at $file (nixith generate-config writes one)"
            file=$(realpath "$file")
            args+=(--argstr configuration "$file" --arg nixpkgs "$(nixpkgs_of "$file")")
            if [ "$action" = nixtui-candidate ]; then
                args+=(--argstr nixtuiSettings "$nixtui_candidate")
            fi
            what=$file
            case $file in /etc/nixos/*)
                say "(the configuration is still in /etc/nixos; NixithOS keeps it in /etc/nixith)" ;;
            esac
        fi

        if [ ${#only[@]} -gt 0 ]; then
            local current=/run/current-system
            [ "$profile" = system ] || current=$profilePath
            [ -e "$current/nixith/source.json" ] || die "the running system does not say what it was built from (it was not built by nixith): build it whole once with \`nixith $action\`, then parts of it"
            local list
            list=$(IFS=,; echo "${only[*]}")
            args+=(--argstr only "$list" --arg previous "$(readlink -f "$current/nixith/source.json")")
            say "building only ${list//,/, } of $what; the rest as in $(readlink -f "$current")..."
        else
            say "building the system configuration ($what)..."
        fi

        case $action in
            preview)
                args+=(--arg previewHeadless "$headless")
                if [[ -n $login ]]; then args+=(--argstr previewUser "$login"); fi
                # Protect the launcher and its closure from GC until QEMU exits.
                nix-build --out-link "$work/launcher" "$tree/lib/nixith.nix" -A preview \
                    "${args[@]}" "${nixArgs[@]}" >/dev/null
                "$work/launcher/bin/nixith-preview" "$memory" "$cpus"
                return
                ;;
            nixtui-candidate)
                nix-build --out-link "$nixtui_build_link" "$tree/lib/nixith.nix" -A system "${args[@]}" "${nixArgs[@]}"
                return
                ;;
            dry-build)
                nix-build "$tree/lib/nixith.nix" -A system --dry-run "${args[@]}" "${nixArgs[@]}"
                return
                ;;
            build-vm | build-vm-with-bootloader)
                local attr=config.system.build.vm
                [ "$action" = build-vm ] || attr=config.system.build.vmWithBootLoader
                out=$(nix-build "$tree/lib/nixith.nix" -A "$attr" "${args[@]}" "${nixArgs[@]}")
                say "Done.  The virtual machine can be started by running $(echo "$out"/bin/run-*-vm)"
                return
                ;;
            build)
                out=$(nix-build "$tree/lib/nixith.nix" -A system "${args[@]}" "${nixArgs[@]}")
                ;;
            *)
                out=$(nix-build --no-out-link "$tree/lib/nixith.nix" -A system "${args[@]}" "${nixArgs[@]}")
                ;;
        esac
        [ -n "$out" ] || die "the build gave no system"
        out=${out##*$'\n'}
    fi

    if [ -n "$specialisation" ]; then
        [ -d "$out/specialisation/$specialisation" ] || die "the system has no specialisation $specialisation"
    fi
    local target=$out${specialisation:+/specialisation/$specialisation}

    case $action in
        build)
            # (an if: as a bare `&&` its false test would be the exit status)
            if [ -n "$rollback" ]; then echo "$out"; fi
            ;;
        switch | boot)
            if [ -z "$rollback" ]; then
                nix-env -p "$profilePath" --set "$out"
            fi
            if [ -n "$installBootloader" ]; then export NIXOS_INSTALL_BOOTLOADER=1; fi
            "$target/bin/switch-to-configuration" "$action"
            ;;
        test | dry-activate)
            "$target/bin/switch-to-configuration" "$action"
            ;;
        diff)
            system_diff "$target" /run/current-system "$full"
            ;;
    esac
}

# Activate a prebuilt nixtui configuration through the same command path.
activate_nixtui_candidate() {
    local action=$1 target=$2
    boot_note
    if [[ $action == switch || $action == boot ]]; then
        nix-env -p "$profiles/system" --set "$target" || return
    fi
    "$target/bin/switch-to-configuration" "$action"
}

# nixith diff, nixith why
. @ux@
. @experiments@
. @signedChannel@
. @updateScript@

# what the running system was built from
parts() {
    local sys=${1:-/run/current-system}
    local src=$sys/nixith/source.json
    if [ ! -e "$src" ]; then
        echo "$(readlink -f "$sys") was not built by nixith: it does not say what it was built from."
        return
    fi
    jq -r '
      def what: if .kind == "file" then "\(.config)/\(.file)" else "\(.ref)#\(.name)" end;
      "system:  \(input_filename | sub("/nixith/source.json$"; ""))",
      "base:    \(.base | what)",
      (if (.layers | length) == 0 then "         (built whole: no part rebuilt on its own since)"
       else (.layers | to_entries[] |
         "part \(.key + 1):  \(.value.only | join(", "))\n         from \(.value.source | what)") end)
    ' "$(readlink -f "$src")" | sed "1s|.*|system:  $(readlink -f "$sys")|"
}

install_system() {
    local root=/mnt flake="" file="" args=()
    while [ $# -gt 0 ]; do
        case $1 in
            --root)
                root=$2
                shift 2
                ;;
            --flake)
                flake=$2
                shift 2
                ;;
            --file | -f)
                file=$2
                shift 2
                ;;
            *)
                args+=("$1")
                shift
                ;;
        esac
    done
    [ "$(id -u)" = 0 ] || die "install wants root (sudo nixith install)"
    root=$(realpath "$root")
    [ -n "$flake" ] || [ -n "$file" ] || flake=$(default_flake "$root")

    # nixos-install builds `config.system.build.toplevel` of a file in the
    # store of the new system: here, lib/nixith.nix of the configuration, so
    # that the system says what it was built from.
    local tmp
    tmp=$(mktemp -d)
    # the path goes in now: the trap runs at exit, after this function's
    # locals are gone (and with set -u an unset $tmp fails the install)
    trap "rm -rf $(printf %q "$tmp")" EXIT
    {
        echo "import $tree/lib/nixith.nix {"
        echo "  tree = $tree;"
        echo "  copySources = true;"
        if [ -n "$flake" ]; then
            flake=$(flake_ref "$flake")
            echo "  nixpkgs = $nixpkgs;"
            echo "  flake = \"$flake\";"
        else
            [ -n "$file" ] || file=$(config_file "$root")
            [ -e "$file" ] || die "no configuration at $file (nixith generate-config --root $root writes one)"
            # (the release chosen for the new system: nixpkgs.json next to it)
            echo "  nixpkgs = $(nixpkgs_of "$file");"
            echo "  configuration = \"$(realpath "$file")\";"
        fi
        echo "}"
    } > "$tmp/system.nix"
    if [ -n "$flake" ]; then
        args+=(--option extra-experimental-features "nix-command flakes")
    fi
    nixos-install --root "$root" --file "$tmp/system.nix" "${args[@]}"
}

generate_config() {
    local root="" dir="" args=()
    while [ $# -gt 0 ]; do
        case $1 in
            --root)
                root=$2
                args+=("$1" "$2")
                shift 2
                ;;
            --dir)
                dir=$2
                shift 2
                ;;
            *)
                args+=("$1")
                shift
                ;;
        esac
    done
    if [ -z "$dir" ]; then
        root=${root%/}
        dir=$root/etc/nixith
    fi
    nixos-generate-config --dir "$dir" "${args[@]}"
}

# As `nix-env --list-generations`, but from the links themselves: nix-env
# takes the profile's lock to read it, and a user may not.
generations() {
    local link current n
    current=$(readlink "$profiles/system")
    for link in "$profiles"/system-*-link; do
        [ -L "$link" ] || continue
        n=${link##*/system-}
        n=${n%-link}
        # (the link's own time: what it points to in the store is from 1970)
        printf '%s\t%s%s\n' "$n" "$(stat -c %y "$link" | cut -d. -f1)" \
            "$([ "${link##*/}" = "$current" ] && echo '   (current)')"
    done | sort -n | awk -F'\t' '{ printf "%4s   %s\n", $1, $2 }'
}

nixpkgs_revision() {
    local source=${1:-$nixpkgs} hash pin snapshot
    if [ -s "$source/.git-revision" ]; then
        cat "$source/.git-revision"
        return
    fi
    hash=$(nix-store --query --hash "$source") || return
    hash=$(nix --extra-experimental-features nix-command hash convert --to sri "$hash") || return
    snapshot=$(jq -r '.base.config // empty' /run/current-system/nixith/source.json 2>/dev/null) || snapshot=
    for pin in "$snapshot/nixpkgs.json" "$tree/lib/nixpkgs.json" "$tree/lib/nixpkgs-unstable.json"; do
        [ -r "$pin" ] || continue
        if jq -er --arg hash "$hash" 'select(.sha256 == $hash) | .rev // empty' "$pin"; then
            return 0
        fi
    done
    return 1
}

version() {
    local sys=/run/current-system
    case ${1:-} in
        --json)
            jq -n --arg v "$(cat $sys/nixos-version)" --arg r "$(nixpkgs_revision 2>/dev/null || true)" \
                '{nixithVersion: $v} + (if $r == "" then {} else {nixpkgsRevision: $r} end)'
            ;;
        --revision)
            nixpkgs_revision 2>/dev/null || die "the nixpkgs of this system has no revision"
            ;;
        --configuration-revision)
            cat $sys/configuration-revision 2> /dev/null || true
            ;;
        *)
            . /etc/os-release
            echo "${VERSION:-$(cat $sys/nixos-version)}"
            ;;
    esac
}

# The private nixtui reporter also uses the read-only CLI helpers above.
[[ ${BASH_SOURCE[0]} != "$0" ]] && return 0

# (also as nixith-install, nixith-generate-config, ...: nixith install, ...)
case ${0##*/} in
    nixith-*)
        command=${0##*/}
        command=${command#nixith-}
        ;;
    *)
        command=${1:-help}
        [ $# -gt 0 ] && shift
        ;;
esac
# (nixith-rebuild switch = nixith switch)
if [ "$command" = rebuild ]; then
    command=${1:-help}
    [ $# -gt 0 ] && shift
fi
case $command in
    switch | boot | test | build | dry-build | dry-run | dry-activate | diff | build-vm | build-vm-with-bootloader | rollback)
        [ "$command" = dry-run ] && command=dry-build
        build_system "$command" "$@"
        ;;
    preview) preview_system "$@" ;;
    why) why_unit "$@" ;;
    graph) service_graph "$@" ;;
    services) exec "$services_tui" "$@" ;;
    parts) parts "$@" ;;
    update) system_update "$@" ;;
    channel) channel "$@" ;;
    package) package_experiment "$(nixpkgs_of "$(config_file)")" "$@" ;;
    time-machine) time_machine "$@" ;;
    bootstrap) bootstrap "$(nixpkgs_of "$(config_file)")" "$@" ;;
    manual)
        language=${1:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}
        case $language in
            ru | ru_*) manual=$tree/docs/ru/manual.md ;;
            *) manual=$tree/docs/manual.md ;;
        esac
        if [ -t 0 ] && [ -t 1 ]; then
            LESSSECURE=1 exec less -- "$manual"
        fi
        exec cat -- "$manual"
        ;;
    generations | list-generations)
        generations "$@"
        boot_note
        ;;
    boot-status)
        command -v nixith-boot-assess > /dev/null 2>&1 || die "this system has no boot assessment (nixithos.bootAssessment.enable)"
        if [ "${1:-}" = --ack ]; then
            exec nixith-boot-assess ack
        fi
        exec nixith-boot-assess status
        ;;
    snapshots)
        command -v nixith-snapshots > /dev/null 2>&1 || die "this system takes no snapshots (nixithos.snapshots.enable, on btrfs)"
        exec nixith-snapshots "$@"
        ;;
    install) install_system "$@" ;;
    generate-config) generate_config "$@" ;;
    enter) exec nixos-enter "$@" ;;
    option)
        file=$(config_file)
        exec nixos-option -I "nixos-config=$file" "$@"
        ;;
    version) version "$@" ;;
    edit)
        file=$(config_file)
        exec "${EDITOR:-nano}" "$file"
        ;;
    help | -h | --help) usage ;;
    *)
        usage >&2
        exit 1
        ;;
esac
