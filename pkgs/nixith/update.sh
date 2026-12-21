# Sourced by nixith.sh. Release tags are ordered by version, including .N
# respins. Ignore unrelated tags and resolve annotated tags to their commit.
update_latest() {
    channel_git ls-remote --tags "$1" |
        awk '{
            tag = $2
            sub(/^refs\/tags\//, "", tag)
            peeled = sub(/\^\{\}$/, "", tag)
            if (tag ~ /^[0-9][0-9]\.[0-9][0-9]-[0-9]{8}(\.[0-9]+)?$/ &&
                $1 ~ /^[0-9a-f]{40}$/ && (peeled || !(tag in commits)))
                commits[tag] = $1
        } END { for (t in commits) print t, commits[t] }' |
        LC_ALL=C sort -V -k1,1 | tail -1
}

update_fetch() {
    local url=$1 rev=$2 dir=$3
    channel_git init --quiet --bare "$dir/repo"
    channel_git -C "$dir/repo" fetch --quiet --depth=1 --no-tags -- "$url" "$rev"
    [[ $(channel_git -C "$dir/repo" rev-parse --verify 'FETCH_HEAD^{commit}') == "$rev" ]] ||
        die "the fetched commit does not match $rev"
    mkdir "$dir/nixithos"
    channel_git -C "$dir/repo" --work-tree="$dir/nixithos" checkout --quiet "$rev" -- .
    [[ -f $dir/nixithos/lib/nixith.nix && -f $dir/nixithos/pkgs/nixith/update.sh ]] ||
        die "this revision does not support nixith update"
}

# Follow only pins shipped by this CLI. A custom or signed channel remains
# under the administrator's control, even if its branch is called unstable.
update_pin() {
    local pin=$1 src=$2 name old new
    if ! old=$(valid_channel_pin < "$pin"); then
        say "Keeping the custom Nixpkgs pin in $pin."
        return 0
    fi
    for name in nixpkgs.json nixpkgs-unstable.json; do
        if [[ $old == "$(valid_channel_pin < "$tree/lib/$name")" ]]; then
            new=$(valid_channel_pin < "$src/lib/$name") || die "invalid release pin"
            if [[ $old != "$new" ]]; then
                printf '%s\n' "$src/lib/$name"
            fi
            return 0
        fi
    done
    say "Keeping the custom Nixpkgs pin in $pin."
}

# Called only under the profile lock. A failed live switch may have already
# changed running services, so restore the boot default without a second
# automatic live switch.
update_activate() {
    local out=$1 rc
    [[ -x $out/bin/switch-to-configuration ]] || die "invalid update result"
    if [[ $out == "$oldsys" ]]; then
        say "The running system is already current."
        return 0
    fi
    if [[ $action == switch && -r $oldsys/init-interface-version && -r $out/init-interface-version &&
          $(< "$oldsys/init-interface-version") != "$(< "$out/init-interface-version")" ]]; then
        die "the init interface changes; run nixith update with --boot instead"
    fi
    system_diff "$out" /run/current-system
    [[ $(readlink "$profiles/system") == "$oldgen" ]] || die "system profile changed during build"
    if [[ -n $next ]]; then
        [[ $(sha256sum < "$pin") == "$oldpin" ]] || die "pin changed during build"
        staged=$(mktemp "$dir/.nixpkgs.XXXXXXXX")
        install -m 0644 "$next" "$staged"
    fi
    boot_note
    nix-env -p "$profiles/system" --set "$out"
    if "$out/bin/switch-to-configuration" "$action"; then
        if [[ -n $staged ]]; then mv -fT -- "$staged" "$pin"; staged=; fi
        if [[ $action == boot ]]; then say "Reboot to start the new generation."; fi
    else
        rc=$?
        say "Activation failed. Restoring the previous boot default."
        oldgen=${oldgen#system-}
        nix-env -p "$profiles/system" --switch-generation "${oldgen%-link}"
        "$oldsys/bin/switch-to-configuration" boot
        exit "$rc"
    fi
}

system_update() (
    local url=https://github.com/YoungEscapist/nixithos.git
    local action= scope= source= file= link= tag= rev= latest= installed= current=
    local tmp= staged= pin next= oldpin= dir out oldgen oldsys built= packageSet
    while (( $# )); do
        case $1 in
            -h|--help)
                cat <<'HELP'
Usage: nixith update [--check | --build | --boot | --switch] [--system | --packages]
                     [--local | --rev COMMIT] [--file FILE] [--out-link PATH]
       nixith update --built PATH [--boot | --switch]
       nixith update --rollback
  Default: follow the newest NixithOS release tag and its matching Nixpkgs
  pin, build the full configuration and select it for the next boot.
  --check     show release and pin changes without building or activating
  --build     build only (./result or --out-link PATH)
  --switch    also activate now
  --system    keep the current Nixpkgs pin
  --packages  keep this NixithOS tree, follow only the release's Nixpkgs pin
  --local     use the sources bundled with this CLI, without querying GitHub
  --rev       fetch an explicit full Git commit from the NixithOS repository
  --built     activate an already built and trusted local system, keeping the pin
  --rollback  select the previous generation for the next boot
HELP
                return 0 ;;
            --check|--build|--boot|--switch|--rollback)
                [[ -z $action ]] || die "choose one update action"
                action=${1#--} ;;
            --system|--packages)
                [[ -z $scope ]] || die "choose either --system or --packages"
                scope=${1#--} ;;
            --local|--rev)
                [[ -z $source ]] || die "choose either --local or --rev"
                source=${1#--}
                if [[ $source == rev ]]; then
                    [[ ${2:-} =~ ^[0-9a-f]{40}$ ]] || die "--rev needs a full commit hash"
                    rev=$2
                    shift
                fi ;;
            --file|--out-link|--built)
                [[ -n ${2:-} ]] || die "$1 needs a path"
                case $1 in
                    --file) file=$2 ;;
                    --built) built=$2 ;;
                    --out-link) link=$2 ;;
                esac
                shift ;;
            *) die "unknown update option: $1 (see nixith update --help)" ;;
        esac
        shift
    done
    action=${action:-boot}
    [[ -z $link || $action == build ]] || die "--out-link requires --build"
    if [[ -n $built ]]; then
        [[ ( $action == boot || $action == switch ) && -z $scope$source$file ]] ||
            die "--built only accepts --boot or --switch"
    fi
    if [[ $action == boot || $action == switch || $action == rollback ]]; then
        [[ $(id -u) == 0 ]] || die "run as root or use --check or --build"
        exec 8>"$profiles/.nixith-update.lock"
        flock -n 8 || die "another update is in progress"
        if [[ $action == rollback ]]; then
            [[ -z $scope$source$file ]] || die "--rollback takes no other options"
            build_system boot --rollback
            return
        fi
        oldgen=$(readlink "$profiles/system")
        oldsys=$(readlink -f "$profiles/system")
        [[ $oldgen =~ ^system-[0-9]+-link$ && $oldsys == "$(readlink -f /run/current-system)" ]] ||
            die "the boot default differs from the running system; resolve the pending generation first"
    fi
    if [[ -n $built ]]; then
        out=$(realpath -e -- "$built")
        [[ $out =~ ^/nix/store/[a-z0-9]{32}-[^/]+$ && -f $out/nixith/source.json ]] ||
            die "expected a NixithOS system in the local Nix store"
        nix-store --query --hash "$out" >/dev/null
        update_activate "$out"
        return
    fi
    if [[ -z $file ]]; then
        [[ -z $(default_flake) ]] || die "update your flake inputs and use nixith boot --flake"
        file=$(config_file)
    fi
    file=$(realpath -e -- "$file")
    dir=$(dirname "$file")
    pin=$dir/nixpkgs.json
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"; if [[ -n $staged ]]; then rm -f -- "$staged"; fi' EXIT
    local src=$tree
    if [[ $source != local ]]; then
        if [[ -z $rev ]]; then
            latest=$(update_latest "$url")
            [[ -n $latest ]] || die "no NixithOS release tags found"
            read -r tag rev <<< "$latest"
            # The last release before the updater. Never replace a local
            # development build with a tree which loses the command.
            installed=26.11-20261220
            if [[ -f $tree/.nixith-release ]]; then
                read -r installed current < "$tree/.nixith-release"
            fi
            say "Latest NixithOS release: $tag ($rev)"
            if [[ $installed == "$tag" && -n $current && $current != "$rev" ]]; then
                die "the installed release tag has moved; inspect it before using --rev"
            fi
            if [[ $(printf '%s\n' "$installed" "$tag" | sort -V | tail -1) == "$installed" ]]; then
                say "No newer release. Keeping the bundled NixithOS tree."
                rev=
            fi
        fi
        if [[ -n $rev ]]; then
            say "Fetching NixithOS $rev"
            update_fetch "$url" "$rev" "$tmp"
            src=$tmp/nixithos
            [[ ! -e $src/.nixith-release && ! -L $src/.nixith-release ]] ||
                die "reserved release metadata path"
            if [[ -n $tag ]]; then printf '%s %s\n' "$tag" "$rev" > "$src/.nixith-release"; fi
        fi
    fi
    if [[ -e $pin ]]; then
        jq -e '.rev and .sha256' "$pin" >/dev/null || die "invalid pin in $pin"
        oldpin=$(sha256sum < "$pin")
        if [[ $scope != system ]]; then next=$(update_pin "$pin" "$src"); fi
        say "Nixpkgs: $(jq -r '.rev' "$pin") -> $(jq -r '.rev' "${next:-$pin}")"
    else
        # A bootstrap CLI can have a different default from the running system.
        local running
        running=$(jq -r '.base.nixpkgs // empty' /run/current-system/nixith/source.json 2>/dev/null) || running=
        if [[ $running =~ ^/nix/store/[a-z0-9]{32}-[a-zA-Z0-9._+-]+$ && -d $running ]]; then
            nixpkgs=$running
        fi
        say "No nixpkgs.json. Using $nixpkgs."
    fi
    if [[ $scope == packages ]]; then src=$tree; fi
    if [[ $src == "$tree" ]]; then say "Using bundled sources: $tree"; fi
    if [[ $action == check ]]; then return 0; fi
    if [[ $action != build && $source != local && $src == "$tree" && -z $next ]]; then
        say "Nothing to update."
        return 0
    fi
    if [[ -n $next ]]; then
        [[ ! -L $pin ]] || die "refusing to replace a symlinked pin"
        mkdir "$tmp/config"
        cp -a -- "$dir/." "$tmp/config/"
        install -m 0644 "$next" "$tmp/config/nixpkgs.json"
        file=$tmp/config/$(basename "$file")
    fi
    if [[ $src != "$tree" ]]; then
        tree=$(nix-store --add "$src")
    fi
    if [[ $action == build && -z $link ]]; then link=./result; fi
    packageSet=$(nixpkgs_of "$file")
    out=$(nix-build "$tree/lib/nixith.nix" -A system --arg tree "$tree" \
        --argstr configuration "$file" --arg nixpkgs "$packageSet" \
        --out-link "${link:-$tmp/result}")
    if [[ $action == build ]]; then printf '%s\n' "$out"; return 0; fi
    update_activate "$out"
)
