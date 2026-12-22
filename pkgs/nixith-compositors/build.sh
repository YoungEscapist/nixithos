set -euo pipefail

# The bindings and the Rattle runtime target the Linux x86-64 ABI.
case "$(pkg-config --modversion wlroots-0.20)" in
    0.20.2|0.20.3) ;;
    *) echo "Check the wlroots ABI before updating DWR Rattle" >&2; exit 1 ;;
esac
args=(--library-crates core,os,access,heap,global,alloc,std --crate-name "$1")
deps=()
for c in core std; do
    deps+=(--interface "$RATTLE_STD/$c.interface" --codegen-interface "$RATTLE_STD/$c.codegen-interface")
done
objects=("$RATTLE_STD"/{core,os,access,heap,global,alloc,std}.object)
libs=(wlroots-0.20 wayland-server xkbcommon libinput)
extra=()
if [[ $1 == iwc ]]; then
    libs+=(lua)
    extra+=(iwc.c)
fi

build() {
    local module=$1
    "$RATTLE" object "${args[@]}" --output "$module.obj" --baseline "${deps[@]}" "$PWD/$module.rt"
    "$RATTLE" imports "${args[@]}" --output "$module.o" "${objects[@]}" "$module.obj"
    cc "$module.o" "${extra[@]}" -o "$module.image" $(pkg-config --cflags --libs "${libs[@]}") -lm -pthread
    "$RATTLE" link --unproved "${args[@]}" --foreign-stack 4194304 --output "$module" \
        --image "$module.image" "${objects[@]}" "$module.obj"
    chmod +x "$module"
}

build main
if [[ $1 == dwr ]]; then build checks; fi
