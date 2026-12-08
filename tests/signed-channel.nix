{ pkgs }:
pkgs.runCommand "nixith-signed-channel-test" {
  nativeBuildInputs = [ pkgs.gitMinimal pkgs.openssh pkgs.jq pkgs.util-linux ];
} ''
  set -euo pipefail
  . ${../pkgs/nixith/signed-channel.sh}
  export HOME=$TMPDIR/home
  mkdir -p "$HOME" config
  ssh_keygen=$(command -v ssh-keygen)
  config_file() { echo "$PWD/config/configuration.nix"; }
  die() { echo "$*" >&2; exit 1; }

  git init -q -b main feed
  ssh-keygen -q -t ed25519 -N ''' -f "$PWD/trusted"
  ssh-keygen -q -t ed25519 -N ''' -f "$PWD/other"
  printf 'fixture namespaces="git" %s\n' "$(cat trusted.pub)" > allowed-signers
  feed() {
    git -C feed -c user.email=fixture@example.invalid -c user.name=Fixture \
      -c gpg.format=ssh -c "user.signingkey=$PWD/trusted" "$@"
  }
  reject() {
    if signed_channel "$@"; then
      echo "expected channel rejection for $*" >&2
      exit 1
    fi
  }

  install -m 0644 ${../lib/nixpkgs.json} feed/nixpkgs.json
  feed add nixpkgs.json
  feed commit -q -S -m anchor
  anchor=$(feed rev-parse HEAD)
  signed_channel trust fixture "file://$PWD/feed" "$anchor" allowed-signers
  install -m 0644 ${../lib/nixpkgs-unstable.json} feed/nixpkgs.json
  feed add nixpkgs.json
  feed commit -q -S -m update
  signed_channel update fixture
  signed_channel verify fixture
  signed_channel use fixture "$anchor"
  cmp <(jq -cS . ${../lib/nixpkgs.json}) config/nixpkgs.json

  install -m 0644 ${../lib/nixpkgs.json} feed/nixpkgs.json
  feed add nixpkgs.json
  feed -c "user.signingkey=$PWD/other" commit -q -S -m untrusted
  reject update fixture
  feed reset --hard "$anchor"
  reject update fixture
  cmp <(jq -cS . ${../lib/nixpkgs-unstable.json}) <(signed_channel export fixture)
  signed_channel verify fixture

  touch "$out"
''
