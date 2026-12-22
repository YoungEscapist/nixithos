# Exercise the operations used by generateUnits, including cases where
# coreutils must handle an existing link or report a conflict.
{ pkgs }:
pkgs.runCommandLocal "nixith-unit-links" { } ''
  populate() {
    mkdir -p "$out" "$out/service.d"
    mkdir -p "$out/default.target.wants"
    mkdir -p "$out/default.target.wants"
    ln -fs /units/demo.service "$out/"
    ln -sfn ../demo.service "$out/default.target.wants/"
    ln -s "/dir with spaces/overrides.conf" "$out/service.d/"
    ln -sfn demo.service "$out/alias.service"
    ln -sfn /dev/null "$out/alias.service"
    ln -s service.d "$out/directory-link"
    ln -sfn demo.service "$out/directory-link"
    if ln -s other "$out/demo.service" 2>/dev/null; then exit 1; fi
    test "$(basename /units/demo.service)" = demo.service
  }
  (out=$PWD/reference; populate)
  (
    out=$PWD/actual
    ${builtins.readFile ../modules/compat/unit-links.sh}
    populate
  )
  diff -r --no-dereference reference actual
  touch "$out"
''
