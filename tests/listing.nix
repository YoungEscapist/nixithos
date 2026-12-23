# Compare the compact listing to the same user database without it.
{ nixpkgs, system }:
let
  pkgs = import nixpkgs {
    inherit system;
    overlays = [ (import ../pkgs/overlay.nix) ];
  };
  shim = pkgs.nixithos.systemdShim.override { elogind = null; };
in
pkgs.runCommand "nixith-listing" { } ''
  set -eu
  export LC_ALL=C XDG_RUNTIME_DIR="$PWD" UNIT_USER_STATE="$PWD/manager"
  mkdir -p units/example.service.d db/compiled manager/s6-rc
  ln -s "$PWD/db/compiled" manager/s6-rc/compiled
  ln -s "$PWD/units" db/units
  ctl=${shim}/bin/systemctl
  compile() {
    ${pkgs.nixithos.unitc}/bin/unitc --scope user --units "$PWD/units" \
      --runtime /unused --bash ${pkgs.runtimeShell} "$@"
  }
  printf '[Unit]\nWants=example.service\n' > units/default.target
  service() {
    printf '[Unit]\nDescription=First\nDescription=%s\n[Service]\nType=oneshot\nExecStart=/unused\n' "$2" > "units/$1.service"
  }
  service example '  Пример %n = \ *  '
  service empty ""
  service tabs $'tab\tinside'
  service demo@ 'Template %i'
  printf '[Unit]\r\nDescription=CRLF\r\n' > units/lines.target
  printf '[Unit]\nDescription=Drop-in\n' > units/example.service.d/override.conf
  ln -s example.service units/alias.service
  compile --out "$PWD/db"
  compile --instance demo@7.service --out "$PWD/manager/units/.instances/demo@7.service"
  test -s db/listing.tsv
  grep -Fqx $'example.service\tservice\toneshot\t1\texample\t  Пример %n = \\ *  ' db/listing.tsv
  compare() {
    "$ctl" --user "$@" > fast
    mv db/listing.tsv db/saved
    "$ctl" --user "$@" > original
    mv db/saved db/listing.tsv
    diff -u original fast
  }
  compare list-units --all
  grep -F 'demo@7.service' fast | grep -F 'Template %i'
  grep -F 'example.service' fast | grep -F 'Пример %n'
  grep -F $'tab\tinside' fast
  grep -F $'CRLF\r' fast
  if grep -F 'alias.service' fast; then exit 1; fi
  # A list can use the compiled description without reopening the fragment.
  mv units/example.service units/saved
  "$ctl" --user list-units --all | grep -F 'example.service' | grep -F 'Пример %n'
  mv units/saved units/example.service
  compare show -P Id alias.service
  grep -Fx example.service fast
  compare is-enabled alias.service
  compare show -P Id demo@7.service
  compare list-unit-files
  compare list-unit-files --no-legend --type=service
  mkdir -p manager/units/example.service
  echo failed > manager/units/example.service/state
  compare list-units --failed --no-legend
  grep -F 'example.service' fast | grep -F failed
  test "$(wc -l < fast)" = 1
  echo active > manager/units/example.service/state
  compare list-units --state=active
  grep -F 'example.service' fast | grep -F active
  # A user manager replaces links to the tables in a new generation.
  # A rollback to a database predating listing.tsv can leave the old
  # listing link behind, or update the index before the other link.
  mkdir previous
  grep -v '^example[.]service' db/index.tsv > previous/index.tsv
  mkdir current
  mv db/index.tsv db/listing.tsv current/
  ln -s "$PWD/current/listing.tsv" db/listing.tsv
  ln -s "$PWD/previous/index.tsv" db/index.tsv
  compare list-unit-files
  if grep -F 'example.service' fast; then exit 1; fi
  grep -v '^example[.]service' current/listing.tsv > previous/listing.tsv
  "$ctl" --user list-unit-files > with_listing
  diff -u original with_listing
  touch "$out"
''
