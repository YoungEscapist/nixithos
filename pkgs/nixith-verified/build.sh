set -euo pipefail
test -s "$proof"
work=$PWD
(
    cd "$tree/rattle"
    source bootstrap/steps.sh
    compile "$compiler" "$work" library/std
)
args=(--library-crates core,os,access,heap,global,alloc,std --crate-name audit)
deps=()
for lib in core std; do
    deps+=(--interface "$lib.interface" --codegen-interface "$lib.codegen-interface")
done
"$compiler" object "${args[@]}" --output audit.obj --baseline "${deps[@]}" "$sources/main.rt"
objects=(core.object os.object access.object heap.object global.object alloc.object std.object audit.obj)
"$compiler" imports "${args[@]}" --output audit.o "${objects[@]}"
cc audit.o -o audit.image -pthread
# Only policy.rt is proved. The stdin adapter and executable are outside that proof.
"$compiler" link --unproved "${args[@]}" --output "$out" --image audit.image "${objects[@]}"
chmod +x "$out"
