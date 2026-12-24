# Exercise the profile on a minimal machine, using only synthetic local data.
{ pkgs, lib, ... }:

let
  profile = (import ../profiles).rednix;
  # Test the module in isolation so the base system cannot supply missing tools.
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
            config.nixithos.profiles.rednix.groups = groups;
          }
        ];
      };
    in
    map lib.getName selection.config.environment.systemPackages;
  rejects = groups: !(builtins.tryEval (builtins.deepSeq (packages groups) true)).success;
in
{
  name = "rednix-profile";
  nodes.machine = {
    imports = [
      ./configs/minimal-node.nix
      profile
    ];
    networking.useDHCP = false;
  };

  testScript =
    assert packages [ "logs" "logs" ] == [ "bat" "jq" "lnav" "ripgrep" ];
    assert packages [ "system" "files" ] == [ "htop" "procs" "exiv2" "fd" "file" "unzip" ];
    assert rejects [ ] && rejects [ "unknown" ];
    ''
      machine.start()
      machine.wait_for_unit("multi-user.target")

      with subtest("read a local log with each log viewer"):
          machine.succeed("""echo '{"level":"info","message":"profile-ready"}' > /tmp/sample.json""")
          machine.succeed("jq -e '.level == \"info\"' /tmp/sample.json")
          machine.succeed("bat --plain --paging=never /tmp/sample.json | rg -F profile-ready")
          machine.succeed("lnav -n /tmp/sample.json | grep -F profile-ready")

      with subtest("identify files and read metadata"):
          machine.succeed("fd --type f '^sample[.]json$' /tmp | grep -Fx /tmp/sample.json")
          machine.succeed("file --brief --mime-type /tmp/sample.json | grep -Fx application/json")
          machine.succeed("exiv2 -V", "unzip -v")

      with subtest("process viewers run without a desktop"):
          machine.succeed("htop --version", "procs --version")
    '';
}
