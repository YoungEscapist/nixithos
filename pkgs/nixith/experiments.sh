# Sourced by nixith. These commands evaluate packages without modifying the
# system profile or the configuration.
package_name() {
    [[ $1 =~ ^[A-Za-z0-9_+-]+([.][A-Za-z0-9_+-]+)*$ ]]
}

package_experiment() {
    local package_set=$1
    shift
    local action=${1:-help}
    if [[ $action == help || $action == --help ]]; then
        cat <<'HELP'
Usage: nixith package build|plan|check|shell PACKAGE... [transformations] [-- COMMAND...]
  --with-source PACKAGE=PATH|URL   change a source; URL needs --source-hash
  --source-hash PACKAGE=HASH       pin a downloaded source archive (SRI SHA-256)
  --with-version PACKAGE=VERSION   set the version for a different source
  --with-git-url PACKAGE=URL       use a Git repository as the source
  --with-commit PACKAGE=REV        pin the Git source to a full commit
  --with-branch PACKAGE=REF        branch or ref to fetch, optionally with a commit
  --with-input PACKAGE=OTHER       substitute a named package input through its scope
HELP
        return
    fi
    case $action in build|plan|check|shell) ;; *) die "unknown package action: $action" ;; esac
    shift
    local key flag spec attr value request='{"packages":[],"changes":{}}'
    local -a packages=() command=() args=()
    while (($#)); do
        case $1 in
            --) shift; command=("$@"); break ;;
            --with-*|--source-hash*)
                flag=${1%%=*}
                if [[ $1 == *=* ]]; then
                    spec=${1#*=}
                else
                    (($# >= 2)) || die "$flag requires PACKAGE=VALUE"
                    spec=$2
                    shift
                fi
                attr=${spec%%=*}
                value=${spec#*=}
                [[ $spec == *=* && -n $value ]] && package_name "$attr" || die "$flag requires PACKAGE=VALUE"
                case $flag in
                    --with-source)
                        key=source
                        if [[ $value != https://* ]]; then
                            value=$(realpath -e -- "$value") || die "source for $attr must be an existing path or HTTPS URL"
                        fi
                        ;;
                    --source-hash)
                        key=hash
                        [[ $value =~ ^sha256-[A-Za-z0-9+/]{43}=$ ]] || die "expected an SRI SHA-256 hash for $attr"
                        ;;
                    --with-version) key=version ;;
                    --with-git-url)
                        key=git
                        case $value in
                            https://*|ssh://*|file://*) ;;
                            *) value=$(realpath -e -- "$value") || die "Git source must be a repository path, HTTPS or SSH URL" ;;
                        esac
                        ;;
                    --with-commit)
                        key=rev
                        [[ $value =~ ^[0-9a-f]{40}$ ]] || die "expected a full Git commit for $attr"
                        ;;
                    --with-branch) key=ref ;;
                    --with-input) key=input; package_name "$value" || die "invalid replacement package: $value" ;;
                    *) die "unknown package transformation: $flag" ;;
                esac
                request=$(jq -c --arg attr "$attr" --arg key "$key" --arg value "$value" \
                    '.changes[$attr][$key] = $value' <<< "$request")
                ;;
            -*) die "unknown package option: $1" ;;
            *) package_name "$1" || die "invalid package name: $1"; packages+=("$1") ;;
        esac
        shift
    done
    ((${#packages[@]})) || die "choose at least one package"
    [[ $action == shell || ${#command[@]} == 0 ]] || die "a command after -- requires package shell"
    request=$(jq -c --args '.packages = $ARGS.positional' -- "${packages[@]}" <<< "$request")
    jq -e '
      all(.changes[];
        if has("input") then keys == ["input"]
        elif has("git") or has("rev") or has("ref") then (has("source") or has("hash")) | not
        elif has("source") then (has("rev") or has("ref") or (has("hash") != (.source | startswith("https://")))) | not
        else false end)
    ' <<< "$request" >/dev/null || die "invalid transformation combination; see nixith package --help"
    args=(--arg nixpkgs "$package_set" --argstr spec "$request")
    case $action in
        build) nix-build "$tree/lib/package-experiment.nix" -A selected "${args[@]}" ;;
        plan) nix-build "$tree/lib/package-experiment.nix" --dry-run -A selected "${args[@]}" ;;
        check) nix-build "$tree/lib/package-experiment.nix" --check --no-out-link -A selected "${args[@]}" ;;
        shell)
            if ((${#command[@]})); then
                local shell_command
                printf -v shell_command '%q ' "${command[@]}"
                nix-shell "$tree/lib/package-experiment.nix" -A shell "${args[@]}" --run "$shell_command"
            else
                nix-shell "$tree/lib/package-experiment.nix" -A shell "${args[@]}"
            fi
            ;;
    esac
}

# Resolve a saved generation without relying on what is active at the moment.
saved_system() {
    local value=$1 target
    case $value in
        current) value=/run/current-system ;;
        booted) value=/run/booted-system ;;
        *) [[ ! $value =~ ^[0-9]+$ ]] || value=$profiles/system-$value-link ;;
    esac
    target=$(readlink -e -- "$value") && [[ -d $target ]] || die "system or generation unavailable: $1"
    printf '%s\n' "$target"
}

service_graph() {
    local target=current unit='' format=dot reverse=false db
    while (($#)); do
        case $1 in
            --system|--generation|--from)
                (($# >= 2)) || die "$1 requires an argument"
                if [[ $1 == --from ]]; then unit=$2; else target=$2; fi
                shift ;;
            --dot|--json|--text) format=${1#--} ;;
            --reverse) reverse=true ;;
            -h|--help)
                echo 'Usage: nixith graph [--generation ID | --system PATH] [--from UNIT [--reverse]] [--dot | --json | --text]'
                return ;;
            *) die "unknown graph option: $1" ;;
        esac
        shift
    done
    target=$(saved_system "$target") || return
    db=$target/s6-db
    [[ -r $db/deps.tsv && -r $db/manifest.json ]] || die "this system has no saved unit dependency data"
    jq -nr --arg unit "$unit" --arg format "$format" --argjson reverse "$reverse" \
        --slurpfile m "$db/manifest.json" --rawfile deps "$db/deps.tsv" -f "$tree/lib/service-graph.jq"
}

bootstrap() {
    local package_set=$1 action=${2:-report} drv
    [[ $# -le 2 ]] || die "unexpected bootstrap arguments"
    local -a args=("$tree/lib/bootstrap.nix" --arg nixpkgs "$package_set")
    case $action in
        report) nix-instantiate --eval --strict --json "${args[@]}" -A report | jq . ;;
        graph)
            drv=$(nix-instantiate "${args[@]}" -A compiler) || return
            nix-store --query --graph "$drv" ;;
        check)
            # Nixpkgs distributes the hash-pinned Stage0 source bundle as a
            # fixed-output cache artifact. Realize it before disabling substitutes.
            nix-build "${args[@]}" -A seedInputs --no-out-link
            nix-build "${args[@]}" -A seedCheck --no-out-link --option substitute false
            nix-build "${args[@]}" -A seedCheck --no-out-link --option substitute false --check
            ;;
        rebuild)
            nix-build "${args[@]}" -A seedInputs --no-out-link
            nix-build "${args[@]}" -A compiler --no-out-link --option substitute false
            ;;
        --help|-h)
            echo 'Usage: nixith bootstrap [report|graph|check|rebuild]' ;;
        *) die "unknown bootstrap action: $action" ;;
    esac
}

pinned_package_set() {
    NIXITH_TEMPORARY_PIN=$1 nix-instantiate --eval --raw --expr \
        "toString (import $tree/lib/pin.nix (builtins.getEnv \"NIXITH_TEMPORARY_PIN\"))"
}

time_machine() (
    local package_set='' system='' meta='' pin_file='' supplied_pin='' action target settings build_dir=''
    local -a args=()
    case ${1:-} in
        --pin)
            (($# >= 3)) || die "--pin requires a file and an action"
            supplied_pin=$2
            shift 2 ;;
        --channel)
            (($# >= 3)) || die "--channel requires a name and an action"
            local channel_name_arg=$2 commit=''
            shift 2
            if [[ ${1:-} == --commit ]]; then
                (($# >= 3)) || die "--commit requires a revision and an action"
                commit=$2
                shift 2
            fi
            target=$(channel_export "$channel_name_arg" "$commit") || return
            ;;
        ''|-h|--help)
            cat <<'HELP'
Usage: nixith time-machine GENERATION|current|booted -- info|export|build|dry-build|package|bootstrap
       nixith time-machine --pin FILE -- build|dry-build|package|bootstrap
       nixith time-machine --channel NAME [--commit CHANNEL_COMMIT] -- build|dry-build|package|bootstrap
Builds are previews or store outputs. They never select or activate a system.
HELP
            return ;;
        *)
            system=$(saved_system "$1") || return
            shift
            meta=$system/nixith/source.json
            [[ -f $meta ]] || die "this generation has no saved source metadata"
            ;;
    esac
    [[ ${1:-} != -- ]] || shift
    action=${1:-info}
    (($# == 0)) || shift
    case $action in
        info|export)
            [[ -n $meta ]] || die "$action requires a saved generation"
            if [[ $action == export ]]; then cat -- "$meta"; else parts "$system"; fi
            return ;;
        build|dry-build|package|bootstrap) ;;
        *) die "unknown time-machine action: $action" ;;
    esac
    if [[ -n $meta ]]; then
        package_set=$(jq -r '.base.nixpkgs // empty' "$meta") || return
        if [[ -z $package_set && ( $action == package || $action == bootstrap ) ]]; then
            die "the generation was built from a flake; use --pin for a standalone package set"
        fi
        args=(--argstr replay "$meta")
        package_set=${package_set:-$nixpkgs}
    else
        if [[ -n $supplied_pin ]]; then
            target=$(valid_channel_pin < "$supplied_pin") || die "invalid Nixpkgs pin: $supplied_pin"
        fi
        build_dir=$(mktemp -d)
        pin_file=$build_dir/nixpkgs.json
        trap 'rm -f -- "$pin_file"; rmdir -- "$build_dir"' EXIT
        printf '%s\n' "$target" > "$pin_file"
        package_set=$(pinned_package_set "$pin_file") || return
        if [[ $action == build || $action == dry-build ]]; then
            settings=$(realpath -e -- "$(config_file)") || die "system config file is unavailable"
            [[ -f $settings && -z $(default_flake) ]] || die "building with a standalone pin requires a file-based configuration"
            args=(--argstr configuration "$settings")
        fi
    fi
    case $action in
        package) package_experiment "$package_set" "$@" ;;
        bootstrap) bootstrap "$package_set" "$@" ;;
        build|dry-build)
            (($# == 0)) || die "unexpected time-machine build arguments"
            if [[ $action == dry-build ]]; then args+=(--dry-run); fi
            nix-build "$tree/lib/nixith.nix" -A system --arg tree "$tree" --arg nixpkgs "$package_set" \
                --extra-experimental-features 'nix-command flakes' "${args[@]}"
            ;;
    esac
)
