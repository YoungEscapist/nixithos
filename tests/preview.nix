# Use the actual preview launcher with a synthetic configuration. A NixOS test
# driver would add a host share, a network device and a root backdoor.
{ eval, hostPkgs }:
let
  base = eval {
    modules = [ ({ lib, modulesPath, pkgs, ... }: {
      imports = [ (modulesPath + "/profiles/minimal.nix") ];
      system.stateVersion = "26.11";
      networking.hostName = "preview-test";
      nixithos.init = "dinit";
      nixithos.snapshots.enable = true;
      s6.channel.enable = false;
      documentation.enable = false;
      users.users.alice.isNormalUser = true;
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "candidate-only" "echo candidate")
      ];
      # Match a --only fileSystems layer, which outranks ordinary mkForce.
      fileSystems = lib.mkOverride 1 {
        "/" = { fsType = "btrfs"; device = "/dev/not-a-root"; };
        "/host" = { fsType = "ext4"; device = "/dev/not-a-host"; };
      };
      swapDevices = [ { device = "/dev/not-a-swap"; } ];
      boot.resumeDevice = "/dev/not-a-swap";
      boot.initrd.luks.devices.root.device = "/dev/not-a-luks";
      boot.loader.limine.enable = true;
      boot.loader.efi.canTouchEfiVariables = true;
      virtualisation.vmVariant.virtualisation = {
        qemu.options = [ "-invalid-guest-option" ];
        sharedDirectories.unwanted = { source = "/unused"; target = "/host"; };
      };
      nix.settings.substituters = lib.mkForce [ ];
    }) ];
  };
  preview = import ../lib/preview.nix { inherit base hostPkgs; headless = true; };
  inherit (preview.guest) config;
  bad = import ../lib/preview.nix { inherit base hostPkgs; user = "root"; };
in
assert preview.login == "alice";
assert !(builtins.tryEval bad.login).success;
assert config.fileSystems."/".fsType == "tmpfs" && !(config.fileSystems ? "/host");
assert config.boot.initrd.luks.devices == { } && config.boot.resumeDevice == "";
assert config.swapDevices == [ ] && config.virtualisation.sharedDirectories == { };
assert !config.nixithos.snapshots.enable && !config.boot.loader.limine.enable;
hostPkgs.runCommand "nixith-preview-test" {
  requiredSystemFeatures = [ "kvm" ];
  nativeBuildInputs = [ hostPkgs.python3 base.config.system.build.nixith ];
} ''
  set -euo pipefail
  nixith preview --help > help
  grep -q -- '--headless' help
  for arg in '--cpus 0' '--memory -1' '--rollback' '--upgrade' '--profile-name personal'; do
    if nixith preview $arg > log 2>&1; then exit 1; fi
    grep -Eq 'positive|unsupported preview option' log
  done
  export QEMU_OPTS="-invalid-host-option"
  export QEMU_KERNEL_PARAMS="invalid-host-parameter"
  export NIX_DISK_IMAGE="$PWD/never-created"
  export TMPDIR="$PWD/temporary files"
  mkdir "$TMPDIR"
  python3 ${./preview-console.py} ${preview}/bin/nixith-preview
  test ! -e "$NIX_DISK_IMAGE"
  test ! -e result
  test -z "$(ls -A "$TMPDIR")"
  touch "$out"
''
