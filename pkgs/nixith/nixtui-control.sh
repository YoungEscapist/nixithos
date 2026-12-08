#!@shell@
# Invoked under sudo by nixtui for changes to saved system state.
set -euo pipefail
. "@nixith@"

[[ $EUID = 0 ]] || die "this operation needs sudo"
install -d -m 0755 /run/nixtui
exec 9>/run/nixtui/control.lock
@flock@ -x 9

case $1 in
    apply-settings)
        (( $# >= 4 )) || die "apply-settings needs a fingerprint, settings and an activation mode"
        case $4 in
            switch|boot|test) action=$4 ;;
            *) die "unknown activation mode" ;;
        esac
        configuration=/etc/nixith/configuration.nix
        settings=/etc/nixith/nixtui-settings.json
        [[ -f $configuration && ! -L $configuration && ! -e /etc/nixith/flake.nix ]] ||
            die "the quick editor needs the default file-based configuration"
        [[ ! -L $settings ]] || die "$settings is a symbolic link"
        previous=
        if [[ -e $settings ]]; then
            previous=$(cat -- "$settings")
        fi
        fingerprint=$(printf '%s' "$previous" | sha256sum | cut -d' ' -f1)
        [[ $fingerprint = "$2" ]] || die "settings changed while editing; reload them first"
        build_dir=$(mktemp -d /run/nixtui/build.XXXXXXXX)
        nixtui_candidate=
        trap 'rm -rf -- "$build_dir"; if [[ -n $nixtui_candidate ]]; then rm -f -- "$nixtui_candidate"; fi' EXIT
        nixtui_candidate=$(mktemp /etc/nixith/.nixtui-settings.XXXXXXXX)
        nixtui_build_link=$build_dir/system
        jq -eS '
          def valid_name: test("^[A-Za-z0-9_+-]+([.][A-Za-z0-9_+-]+)*$");
          select(type == "object" and keys == ["packages", "services"])
          | select((.packages | type == "array" and all(.[]; type == "string" and valid_name))
                   and (.services | type == "object" and all(to_entries[]; (.key | valid_name)
                        and (.value | type == "boolean"))))
          | .packages |= unique
        ' <<< "$3" > "$nixtui_candidate" || die "invalid settings"
        shift 4
        scope=()
        for path in "$@"; do
            [[ $path =~ ^[A-Za-z0-9_+-]+([.][A-Za-z0-9_+-]+)*$ ]] || die "invalid option path: $path"
            scope+=(--only "$path")
        done
        build_system nixtui-candidate --file "$configuration" "${scope[@]}"
        target=$(readlink -e -- "$nixtui_build_link") || die "the build produced no system"
        [[ -x $target/bin/switch-to-configuration ]] || die "the build produced no activation command"
        chmod 0644 "$nixtui_candidate"
        mv -fT -- "$nixtui_candidate" "$settings"
        nixtui_candidate=
        printf 'Saved %s\n' "$settings"
        activate_nixtui_candidate "$action" "$target" ||
            die "settings were saved and built, but activation failed"
        ;;
    boot|switch|test|delete)
        action=$1 number=$2 expected=$3
        [[ $number =~ ^[0-9]+$ ]] || die "invalid generation number"
        profile=$profiles/system
        link=$profile-$number-link
        [[ -L $link ]] || die "generation $number no longer exists"
        target=$(readlink -e -- "$link") || die "generation $number is unavailable"
        [[ $target == /nix/store/* && $target == "$expected" && -x $target/bin/switch-to-configuration ]] ||
            die "generation $number changed; refresh the list"
        if [[ $action == test ]]; then
            "$target/bin/switch-to-configuration" test
            exit
        fi
        current=$(readlink -- "$profile") || die "the current system profile is unavailable"
        if [[ $action == delete ]]; then
            [[ ${link##*/} != "${current##*/}" &&
               $target != "$(readlink -e /run/current-system || true)" &&
               $target != "$(readlink -e /run/booted-system || true)" ]] ||
                die "the selected, active or booted generation is protected"
            exec nix-env --profile "$profile" --delete-generations "$number"
        fi
        previous=${current##*/}
        previous=${previous#system-}
        previous=${previous%-link}
        [[ $previous =~ ^[0-9]+$ ]] || die "the selected generation could not be determined"
        nix-env --profile "$profile" --switch-generation "$number"
        if "$target/bin/switch-to-configuration" "$action"; then
            printf 'Selected generation %s\n' "$number"
        else
            selected=$(readlink -- "$profile" || true)
            if [[ ${selected##*/} == "${link##*/}" && $previous != "$number" ]]; then
                nix-env --profile "$profile" --switch-generation "$previous" || true
            fi
            die "generation $number could not be applied"
        fi
        ;;
    *) die "unknown nixtui operation" ;;
esac
