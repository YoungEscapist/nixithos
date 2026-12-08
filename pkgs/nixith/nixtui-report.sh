#!@shell@
# Private reports rendered inside nixtui.
set -euo pipefail

. "@nixith@"

doctor_report() {
    local init revision running_nixpkgs active booted selected failed
    IFS= read -r init < /proc/1/comm || init=unknown
    if running_nixpkgs=$(jq -er '.base.nixpkgs // empty' /run/current-system/nixith/source.json 2>/dev/null); then
        revision=$(nixpkgs_revision "$running_nixpkgs" 2>/dev/null) || revision=unknown
    else
        revision=$(/run/current-system/sw/bin/nixith version --revision 2>/dev/null) || revision=unknown
    fi
    active=$(readlink /run/current-system) || active=unknown
    booted=$(readlink /run/booted-system) || booted=unknown
    selected=$(readlink "$profiles/system") || selected=none
    printf 'Host: %s\nNixithOS: %s\nInit (PID 1): %s\nNixpkgs revision: %s\n' \
        "$(host_name)" "$(version)" "$init" "$revision"
    printf '\nSelected profile: %s\nActive system: %s\nBooted system: %s\n' \
        "$selected" "$active" "$booted"
    printf '\nFailed services\n'
    if failed=$(systemctl --no-pager --no-legend --plain --failed list-units --type=service 2>/dev/null); then
        printf '%s\n' "${failed:-None}"
    else
        printf 'The service manager did not report its state.\n'
    fi
    printf '\n'
    if command -v nixith-boot-assess >/dev/null 2>&1; then
        nixith-boot-assess status
    else
        printf 'Boot assessment: unavailable\n'
    fi
}

# Compare installed system closures without running either activation script.
comparison_system() {
    local target=$1
    [[ $target =~ ^[0-9]+$ ]] && target=$profiles/system-$target-link
    target=$(readlink -f -- "$target") || return
    [[ $target == /nix/store/* && -f $target/nixos-version ]] || return 1
    printf '%s\n' "$target"
}

comparison_sizes() {
    local from=$1 to=$2
    {
        nix --extra-experimental-features nix-command path-info --offline --recursive --json --json-format 2 "$from" &&
        nix --extra-experimental-features nix-command path-info --offline --recursive --json --json-format 2 "$to"
    } | jq -se -r '
        def sum_sizes: [ .[].narSize ] | add // 0;
        if length != 2 then error("expected two closures") else
            .[0].info as $old | .[1].info as $new
            | [($old | sum_sizes), ($new | sum_sizes),
               ($new | to_entries | map(select(.key as $path | $old | has($path) | not) | .value.narSize) | add // 0)]
            | @tsv
        end'
}

compare_systems() {
    case $# in
        0)
            local -a recent
            mapfile -t recent < <(generations | tail -n 2 | awk '{ print $1 }')
            [ "${#recent[@]}" = 2 ] || { echo "Two saved generations are needed for comparison."; return 0; }
            set -- "${recent[@]}"
            ;;
        2) ;;
        *) die "enter two generation numbers" ;;
    esac
    local from to services packages sizes old_size new_size extra
    from=$(comparison_system "$1") || die "system or generation unavailable: $1"
    to=$(comparison_system "$2") || die "system or generation unavailable: $2"
    printf 'From %s (%s)\nTo   %s (%s)\n' "$1" "$(cat "$from/nixos-version")" "$2" "$(cat "$to/nixos-version")"

    printf '\nStore size (NAR)\n'
    if sizes=$(comparison_sizes "$from" "$to"); then
        IFS=$'\t' read -r old_size new_size extra <<< "$sizes"
        printf '  Before: %s   After: %s\n  Additional paths relative to the old closure: %s\n' \
            "$(numfmt --to=iec-i --suffix=B "$old_size")" "$(numfmt --to=iec-i --suffix=B "$new_size")" \
            "$(numfmt --to=iec-i --suffix=B "$extra")"
    else
        printf '  Size information unavailable.\n'
    fi

    printf '\nSystem services\n'
    if [ -r "$from/s6-db/switch.tsv" ] && [ -r "$to/s6-db/switch.tsv" ]; then
        services=$(awk -F'\t' '
            $1 !~ /[.]service$/ { next }
            ARGIND == 1 { old[$1] = $0; next }
            !($1 in old) { print "  Added   " $1; next }
            old[$1] != $0 { print "  Changed " $1 }
            { delete old[$1] }
            END { for (unit in old) print "  Removed " unit }
        ' "$from/s6-db/switch.tsv" "$to/s6-db/switch.tsv" | sort)
        printf '%s\n' "${services:-  No service changes.}"
    else
        printf '  A saved service database is unavailable.\n'
    fi

    printf '\nPackages\n'
    if packages=$(closure_diff "$from" "$to"); then
        printf '%s\n' "${packages:-  No package changes.}"
    else
        printf '  Package comparison unavailable.\n'
    fi
}

generation_rows() {
    local link number target stamp flags current active booted
    current=$(readlink "$profiles/system") || current=
    active=$(readlink -e /run/current-system) || active=
    booted=$(readlink -e /run/booted-system) || booted=
    for link in "$profiles"/system-*-link; do
        [[ -L $link ]] || continue
        target=$(readlink -e -- "$link") || continue
        [[ -f $target/nixos-version ]] || continue
        number=${link##*/system-}
        number=${number%-link}
        stamp=$(stat -c %y -- "$link") || continue
        flags=
        [[ ${link##*/} != "${current##*/}" ]] || flags+=selected,
        [[ $target != "$active" ]] || flags+=active,
        [[ $target != "$booted" ]] || flags+=booted,
        printf '%s\t%s\t%s\t%s\t%s\n' "$number" "${stamp%%.*}" "$(cat "$target/nixos-version")" "${flags%,}" "$target"
    done | sort -t $'\t' -k1,1nr
}

settings_report() {
    local configuration flake_dir flake=false supported=false raw='' fingerprint
    configuration=$(config_file)
    flake_dir=$(default_flake)
    if [[ -n $flake_dir ]]; then
        configuration=$flake_dir/flake.nix
        flake=true
    elif [[ $configuration == /etc/nixith/configuration.nix && -f $configuration && ! -L $configuration ]]; then
        supported=true
    fi
    if [[ $supported = true && -e /etc/nixith/nixtui-settings.json ]]; then
        raw=$(cat /etc/nixith/nixtui-settings.json)
    fi
    fingerprint=$(printf '%s' "$raw" | sha256sum | cut -d' ' -f1)
    [[ -n $raw ]] || raw='{"services":{},"packages":[]}'
    jq -n --arg configuration "$configuration" --arg fingerprint "$fingerprint" \
        --argjson flake "$flake" --argjson supported "$supported" --argjson settings "$raw" \
        '{configuration:$configuration, flake:$flake, supported:$supported, fingerprint:$fingerprint, settings:$settings}'
}

case $1 in
    health) doctor_report ;;
    generations) generation_rows ;;
    settings) settings_report ;;
    manual) exec "@nixith@" manual "${2:-en}" ;;
    maintenance)
        df -h /nix/store
        printf '\nUnreachable paths can be previewed with p and removed with g.\n'
        ;;
    garbage-preview)
        nix-store --gc --print-dead | awk '
            NR <= 150 { paths = paths "  " $0 "\n" }
            END {
                printf "Unreachable paths at the time of this preview: %d\n\n", NR
                if (NR > 150) print "First 150 paths:"
                printf "%s", paths
            }
        '
        ;;
    compare)
        shift
        compare_systems "$@"
        ;;
esac
