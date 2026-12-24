pkgs: selected:

let
  inherit (pkgs) lib;
  catalog = import ./catalog.nix;
  groups = lib.unique selected;
  names = lib.concatMap (id: builtins.attrNames catalog.${id}.tools) groups;
  # The index is usable offline. Checking a command never executes it.
  index = pkgs.writeShellScriptBin "nixith-security" ''
    set -eu
    case "''${LC_ALL:-''${LC_MESSAGES:-''${LANG:-}}}" in
      ru*) ru=1 ;;
      *)   ru=0 ;;
    esac
    usage() {
      echo 'nixith-security [--check | ${lib.concatStringsSep " | " groups}]'
    }
    if (( $# > 1 )); then usage >&2; exit 2; fi
    mode=''${1:-}
    case "$mode" in
      ""|--check|${lib.concatStringsSep "|" groups}) ;;
      -h|--help) usage; exit 0 ;;
      *) usage >&2; exit 2 ;;
    esac
    missing=0
    group() {
      local id="$1" label="$2" hint="$4" cmd
      if (( ru )); then label="$3"; hint="$5"; fi
      shift 5
      if [[ $mode == --check ]]; then
        for cmd in "$@"; do
          if ! command -v "$cmd" >/dev/null; then
            printf '%s: %s\n' "$label" "$cmd" >&2
            missing=$((missing + 1))
          fi
        done
      elif [[ -z $mode || $mode == "$id" ]]; then
        printf '%s · %s (%d)\n  %s\n' "$id" "$label" "$#" "$*"
        if [[ -n $mode ]]; then printf '%s\n' "$hint"; fi
      fi
    }
    ${lib.concatMapStringsSep "\n" (id:
      let group = catalog.${id};
      in "group " + lib.escapeShellArgs (
        [ id group.en group.ru group.hint_en group.hint_ru ] ++ builtins.attrValues group.tools
      )
    ) groups}
    if [[ $mode == --check ]]; then
      if (( ru )); then
        echo "Команд в профиле: ${toString (builtins.length names)}. Не найдено: $missing."
      else
        echo "Commands: ${toString (builtins.length names)}. Missing: $missing."
      fi
      exit $((missing > 0))
    fi
  '';
in
map (name: pkgs.${name}) (lib.unique names) ++ [ index ]
