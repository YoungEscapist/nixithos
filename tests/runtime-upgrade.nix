# Cross-tree upgrade and rollback. Run only with the VM test framework.
{
  baseline,
  init ? "ninit",
  # Unpatched dinit switch scripts can block on dependencies they stopped.
  # A test activation leaves the booted generation available for a reboot.
  rebootRollback ? false,
  nixpkgs ? import ../lib/nixpkgs.nix,
}:
let
  source = import ../lib/store-source.nix nixpkgs;
  lib = import "${source}/lib";
  hostPkgs = import nixpkgs { system = builtins.currentSystem; };
  framework = tree: import (tree + "/lib/testing.nix") { inherit lib init; nixpkgs = source; };
  node = version: { modulesPath, pkgs, ... }: {
    imports = [ (modulesPath + "/profiles/minimal.nix") ];
    boot.loader.grub.enable = false;
    system.switch.enable = true;
    virtualisation = { memorySize = 2048; cores = 2; };
    system.stateVersion = "26.11";
    environment.systemPackages = [ pkgs.socat ];
    environment.etc."upgrade-version".text = version;
    systemd.services = {
      # Only the VM test transport must stay connected across the switch.
      backdoor.restartIfChanged = false;
      upgrade-stays = {
        wantedBy = [ "multi-user.target" ];
        restartIfChanged = false;
        serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
      };
      upgrade-changes = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = pkgs.writeShellScript "changed-service" ''
          echo ${version} > /run/upgrade-version
          exec ${pkgs.coreutils}/bin/sleep infinity
        '';
      };
      upgrade-echo.serviceConfig.ExecStart =
        "${pkgs.socat}/bin/socat ACCEPT-FD:3,fork EXEC:${pkgs.coreutils}/bin/cat";
    };
    systemd.sockets.upgrade-echo = {
      wantedBy = [ "sockets.target" ];
      listenStreams = [ "/run/upgrade-echo.sock" ];
    };
  };
  candidate = ((framework ../.).runTest {
    inherit hostPkgs;
    name = "candidate-${init}";
    nodes.machine = node "candidate";
    testScript = "";
  }).nodes.machine.system.build.toplevel;
in
(framework baseline).runTest {
  inherit hostPkgs;
  name = "cross-generation-${init}";
  nodes.machine = {
    imports = [ (node "previous") ];
    virtualisation.additionalPaths = [ candidate ];
  };
  testScript = ''
    from datetime import timedelta
    reboot_rollback = ${if rebootRollback then "True" else "False"}
    machine.start(allow_reboot=reboot_rollback)
    machine.wait_for_unit("multi-user.target")
    candidate = "${candidate}"
    previous = machine.succeed("readlink -f /run/current-system").strip()
    init_path = machine.succeed("readlink -f /proc/1/exe").strip()

    def pid(name):
        return int(machine.succeed(f"systemctl show -p MainPID --value upgrade-{name}"))

    def check(version):
        machine.succeed(
            f"grep -qx {version} /etc/upgrade-version",
            "systemctl is-active --quiet multi-user.target",
            "systemctl is-active --quiet upgrade-stays",
            "systemctl is-active --quiet upgrade-changes",
        )
        machine.wait_until_succeeds(f"grep -qx {version} /run/upgrade-version", timeout=timedelta(seconds=20))
        machine.wait_until_succeeds(
            "ip -o -4 addr show dev eth0 scope global | grep -q ' inet ' && "
            "ip -4 route show default dev eth0 | grep -q '^default '", timeout=timedelta(seconds=45)
        )
        assert machine.succeed("readlink -f /proc/1/exe").strip() == init_path
        assert machine.succeed(
            f"echo {version} | socat -t 5 - UNIX-CONNECT:/run/upgrade-echo.sock"
        ).strip() == version
        result = (pid("stays"), pid("changes"))
        assert min(result) > 1
        return result

    stays, changes = check("previous")
    transitions = [(candidate, "candidate")]
    if not reboot_rollback:
        transitions.append((previous, "previous"))
    for path, version in transitions:
        print(machine.succeed(f"{path}/bin/switch-to-configuration dry-activate 2>&1"))
        assert (pid("stays"), pid("changes")) == (stays, changes)
        print(machine.succeed(f"{path}/bin/switch-to-configuration test 2>&1"))
        machine.succeed(f"test /run/current-system -ef {path}")
        kept, changed = check(version)
        assert kept == stays and changed != changes, (stays, changes, kept, changed)
        print(f"NIXITH_UPGRADE {version} {kept} {changed}")
        changes = changed
    if reboot_rollback:
        before = machine.succeed("cat /proc/sys/kernel/random/boot_id").strip()
        machine.reboot()
        machine.wait_for_unit("multi-user.target")
        machine.succeed(f"test /run/current-system -ef {previous}")
        assert machine.succeed("cat /proc/sys/kernel/random/boot_id").strip() != before
        kept, changed = check("previous")
        print(f"NIXITH_REBOOT_ROLLBACK previous {kept} {changed}")
    machine.shutdown()
  '';
}
