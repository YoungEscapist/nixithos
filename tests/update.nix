{ pkgs }:
pkgs.runCommand "nixith-update-test" {
  nativeBuildInputs = [ pkgs.gitMinimal pkgs.jq pkgs.util-linux ];
} ''
  set -euo pipefail
  export HOME=$TMPDIR/home
  mkdir -p "$HOME" config tree/lib
  tree=$PWD/tree
  filePath=$PWD/config/configuration.nix
  touch "$filePath"
  die() { echo "$*" >&2; exit 1; }
  say() { echo "$*" >&2; }
  config_file() { echo "$filePath"; }
  default_flake() { :; }
  nixpkgs_of() { jq -r .rev "$(dirname "$1")/nixpkgs.json"; }
  . ${../pkgs/nixith/signed-channel.sh}
  . ${../pkgs/nixith/update.sh}

  cp ${../lib/nixpkgs.json} tree/lib/nixpkgs.json
  cp ${../lib/nixpkgs-unstable.json} tree/lib/nixpkgs-unstable.json
  cp tree/lib/nixpkgs-unstable.json config/nixpkgs.json
  git init -q -b main feed
  mkdir -p feed/pkgs/nixith
  cp -r tree/lib feed/
  chmod u+w feed/lib/nixpkgs-unstable.json
  touch feed/lib/nixith.nix feed/pkgs/nixith/update.sh
  next=1111111111111111111111111111111111111111
  jq --arg rev "$next" '.rev=$rev' config/nixpkgs.json >feed/lib/nixpkgs-unstable.json
  git -C feed config user.email test@example.invalid
  git -C feed config user.name test
  git -C feed add .
  git -C feed commit -qm release
  git -C feed tag 27.05-20270101.2
  git -C feed tag -am release 27.05-20270101.10
  git -C feed tag 99.99-bogus
  rev=$(git -C feed rev-parse HEAD)
  url=file://$PWD/feed
  test "$(update_latest "$url")" = "27.05-20270101.10 $rev"
  # Redirect only the hard-coded upstream to the local repository.
  sed "s@https://github.com/YoungEscapist/nixithos.git@$url@" ${../pkgs/nixith/update.sh} > local.sh
  . ./local.sh
  nix-store() { test "$1" = --add; echo "$2"; }
  nix-build() {
    echo "$1" > expression
    shift
    while (( $# )); do
      if [[ $1 == --arg && $2 == nixpkgs ]]; then echo "$3" > selected; fi
      shift
    done
    if [[ -e fail ]]; then return 42; fi
    echo "$PWD/candidate"
  }

  system_update --check
  test ! -e expression
  system_update --build
  grep -F '/nixithos/lib/nixith.nix' expression
  grep -Fx "$next" selected
  cmp config/nixpkgs.json tree/lib/nixpkgs-unstable.json
  system_update --build --system --rev "$rev"
  grep -Fx "$(jq -r .rev config/nixpkgs.json)" selected
  system_update --build --packages
  grep -Fx "$tree/lib/nixith.nix" expression
  grep -Fx "$next" selected
  system_update --local --build
  grep -Fx "$tree/lib/nixith.nix" expression
  touch fail
  set +e
  (set -e; system_update --build)
  status=$?
  set -e
  test "$status" = 42
  cmp config/nixpkgs.json tree/lib/nixpkgs-unstable.json
  if system_update --check --rev bad; then exit 1; fi
  if system_update --switch --check; then exit 1; fi
  if system_update --packages --system; then exit 1; fi
  echo "27.05-20270101.10 $next" > tree/.nixith-release
  if system_update --check; then exit 1; fi
  rm tree/.nixith-release fail
  jq '.branch="custom"' config/nixpkgs.json > custom
  mv custom config/nixpkgs.json
  system_update --build
  grep -Fx "$(jq -r .rev config/nixpkgs.json)" selected
  if system_update --built . --check; then exit 1; fi

  # Simulate both activation outcomes without touching the builder's profile.
  profiles=$PWD/profiles
  mkdir -p profiles candidate/bin previous/bin
  ln -s "$PWD/previous" profiles/system-12-link
  ln -s system-12-link profiles/system
  id() { echo 0; }
  readlink() {
    if [[ $1 == -f && $2 == /run/current-system ]]; then
      echo "$PWD/previous"
    else
      command readlink "$@"
    fi
  }
  system_diff() { test "$1" = "$PWD/candidate"; }
  boot_note() { :; }
  nix-env() {
    test "$2" = "$profiles/system"
    case $3 in
      --set) test "$4" = "$PWD/candidate"; ln -sfn system-13-link profiles/system ;;
      --switch-generation) ln -sfn "system-$4-link" profiles/system ;;
      *) exit 99 ;;
    esac
  }
  cat >candidate/bin/switch-to-configuration <<'SCRIPT'
  #!${pkgs.runtimeShell}
  echo "$1" > action
  if test -e broken; then exit 4; fi
  SCRIPT
  cat >previous/bin/switch-to-configuration <<'SCRIPT'
  #!${pkgs.runtimeShell}
  echo "$1" > restored
  SCRIPT
  chmod +x candidate/bin/* previous/bin/*
  cp -f tree/lib/nixpkgs-unstable.json config/nixpkgs.json
  touch broken
  set +e
  (set -e; system_update --switch)
  status=$?
  set -e
  test "$status" = 4
  test "$(readlink profiles/system)" = system-12-link
  grep -Fx switch action
  grep -Fx boot restored
  cmp config/nixpkgs.json tree/lib/nixpkgs-unstable.json
  rm broken
  system_update
  test "$(readlink profiles/system)" = system-13-link
  grep -Fx boot action
  cmp config/nixpkgs.json feed/lib/nixpkgs-unstable.json
  if system_update --switch; then exit 1; fi
  touch "$out"
''
