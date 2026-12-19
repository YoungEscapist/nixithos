# Source from either Nix build. The generated table lives beside the checked logic.
set -euo pipefail
cd "$tree/rattle"
source bootstrap/steps.sh
logic=(--threads 6 --logic-hashes "$cache/hashes")
if [[ ! -e $cache/hashes ]]; then
    write_call_table "$cache/table/src"
fi
while read -r dir name; do
    src=$PWD/$dir/src
    if [[ $name == RattleCallTable ]]; then src=$cache/table/src; fi
    if [[ ! -e $cache/hashes ]]; then
        mapfile -t files < <(find -L "$src" -name '*.antt' -printf '%P\n' | sort)
        bash bazel/hash_library.sh "$name" "$src" "${files[@]}" >> "$cache/new"
    fi
    logic+=(--logic "$name=$src")
done < <(sed -En '/name = "(compiler_logic|stated_logic|logic)"/,/^\)/ s|.*"//(.*)": "(.*)",|\1 \2|p' bazel/BUILD.bazel |
    sed 's|^antt:std|antt/lib|;s|^antt:native|antt/lib/native|;s|^antt:reals|antt/lib/reals|;s|^antt:text|antt/lib/native-text|;s|^antt:|antt/port/|')
if [[ ! -e $cache/hashes ]]; then
    mv "$cache/new" "$cache/hashes"
    "$compiler" logic --crate-name checked_logic --output "$cache/logic" "${logic[@]}"
fi
logic+=(--checked-logic "$cache/logic")
