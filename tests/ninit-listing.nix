# Check the native listing and the installed shell against the same immutable
# table, controlled service records, and ninit's list protocol.
{ nixpkgs, system }:
let
  pkgs = import nixpkgs {
    inherit system;
    overlays = [ (import ../pkgs/overlay.nix) ];
  };
  locales = pkgs.glibcLocales.override {
    allLocales = false;
    locales = [ "en_US.UTF-8/UTF-8" "ru_RU.UTF-8/UTF-8" ];
  };
  shell = pkgs.nixithos.systemdShim.override { elogind = null; init = "s6"; };
in
pkgs.runCommandCC "nixith-ninit-listing" { nativeBuildInputs = [ pkgs.rustc pkgs.python3 ]; } ''
  set -eu
  export LC_ALL=C
  export LOCALE_ARCHIVE=${locales}/lib/locale/locale-archive
  export SYSTEMCTL_BASH=${pkgs.bash}/bin/bash SYSTEMCTL_SORT=${pkgs.coreutils}/bin/sort
  unset opt_user_forced
  substitute ${shell}/bin/systemctl reference \
    --replace-fail /run/units "$PWD/state" \
    --replace-fail /var/lib/units/timers "$PWD/timers" \
    --replace-fail /run/current-system/sw/bin/ninitctl "$PWD/list"
  chmod +x reference
  cat > list <<'EOF'
  #!${pkgs.runtimeShell}
  test "$1" = list || exit 1
  cat records
  EOF
  chmod +x list
  # The fallback test deliberately selects a nonexistent locale.
  # A shell script here could print a locale warning before running.
  echo 'int main(void) { return 88; }' | $CC -x c - -o fallback
  cp ${../pkgs/ninit/query.rs} query.rs
  substitute ${../pkgs/systemd-shim/systemctl.rs} systemctl.rs \
    --replace-fail /run/units "$PWD/state"
  substitute ${../pkgs/systemd-shim/listing.rs} listing.rs \
    --replace-fail /run/ninitctl "$PWD/control" \
    --replace-fail /var/lib/units/timers "$PWD/timers"
  SYSTEMCTL_SHELL="$PWD/fallback" rustc --edition 2021 -D warnings systemctl.rs -o native
  python3 ${./ninit-listing.py}
  touch "$out"
''
