# The guest has no network adapter. Its unprivileged user sees only test data.
{ pkgs, lib, ... }:
let
  profile = (import ../profiles).cybersecurity;
  catalog = import ../profiles/cybersecurity/catalog.nix;
  ids = builtins.attrNames catalog;
  tools = lib.concatMap (id: builtins.attrNames catalog.${id}.tools) ids;
  commands = lib.concatMap (id: builtins.attrValues catalog.${id}.tools) ids;
  base = lib.concatLists (builtins.attrValues (import ../profiles/rednix/groups.nix pkgs));
  # Evaluate with no base packages so a command already in the VM cannot hide an omission.
  packages = groups:
    let
      selection = lib.evalModules {
        specialArgs = { inherit pkgs; };
        modules = [
          profile
          {
            options.environment.systemPackages = lib.mkOption {
              type = lib.types.listOf lib.types.package;
            };
            config = lib.mkIf (groups != null) {
              nixithos.profiles.cybersecurity.groups = groups;
            };
          }
        ];
      };
    in map toString selection.config.environment.systemPackages;
  rejects = groups: !(builtins.tryEval (builtins.deepSeq (packages groups) true)).success;
  all = packages null;
  subset = packages [ "logs" "logs" ];
in
{
  name = "cybersecurity-profile";
  nodes.machine = {
    imports = [ ./configs/minimal-node.nix profile ];
    virtualisation = {
      vlans = [ ];
      writableStore = true;
      writableStoreUseTmpfs = true;
      qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      memorySize = 2304;
      cores = 2;
    };
    networking.useDHCP = false;
    users.users.fixture.isNormalUser = true;
    environment.systemPackages = [ pkgs.e2fsprogs ];
    environment.etc."tool-fixtures/pixel.jpg".source = pkgs.runCommand "pixel.jpg" { } ''
      printf 'P6\n1 1\n255\nabc' | ${lib.getExe' pkgs.libjpeg "cjpeg"} > "$out"
    '';
    environment.etc."tool-tests.sh".source = ./cybersecurity-tools.sh;
  };

  testScript =
    assert lib.allUnique tools && lib.allUnique commands;
    assert lib.all (pkg: lib.elem (toString pkg) all) base;
    assert builtins.length all == builtins.length tools + 1; # offline index
    assert subset == packages [ "logs" ];
    assert lib.elem (toString pkgs.lnav) subset;
    assert !(lib.elem (toString pkgs.clamav) subset);
    assert rejects [ ] && rejects [ "unknown" ];
    ''
      from datetime import timedelta

      machine.start()
      machine.wait_for_unit("multi-user.target")
      machine.succeed("test -z \"$(ls -1 /sys/class/net | grep -v '^lo$')\"")
      with subtest("each selected tool is available to an ordinary user"):
          machine.succeed("su - fixture -c 'nixith-security --check'")
          machine.succeed("su - fixture -c 'nixith-security' | grep -F 'detection'")
          machine.succeed("LC_ALL= LC_MESSAGES= LANG=ru nixith-security detection | grep -F 'База ClamAV'")
          machine.fail("nixith-security missing")
          machine.fail("env PATH=/nonexistent /run/current-system/sw/bin/nixith-security --check 2>/dev/null")
      failed = []
      for group in ${builtins.toJSON ids}:
          with subtest(f"synthetic fixtures for {group}"):
              status, output = machine.execute(
                  f"su - fixture -c 'bash /etc/tool-tests.sh {group}'",
                  timeout=timedelta(seconds=90),
              )
              if status:
                  print(output)
                  failed.append(group)
      assert not failed, failed
    '';
}
