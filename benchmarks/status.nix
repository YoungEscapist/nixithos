# Compare two clients against the same running manager and service database.
{
  baseline,
  init ? "ninit",
  trial ? "1",
  nixpkgs ? import ../lib/nixpkgs.nix,
}:
let
  source = import ../lib/store-source.nix nixpkgs;
  lib = import "${source}/lib";
  hostPkgs = import nixpkgs { system = builtins.currentSystem; };
  testing = import ../lib/testing.nix { nixpkgs = source; inherit lib init; };
  old = import (baseline + "/benchmarks") { inherit init nixpkgs; };
  shim = "${old.nodes.machine.systemd.package}/bin/systemctl";
  ctl = hostPkgs.callPackage (baseline + "/pkgs/ninit") { };
  before = if init != "ninit" then shim else hostPkgs.runCommand "benchmark-systemctl" { } ''
    # An older shell entry point delegates simple queries to ninitctl.
    # Give it the corresponding client, while keeping the same PID 1.
    if grep -IqF /run/current-system/sw/bin/ninitctl ${shim}; then
      substitute ${shim} "$out" --replace-fail /run/current-system/sw/bin/ninitctl ${ctl}/bin/ninitctl
      chmod +x "$out"
    else
      ln -s ${shim} "$out"
    fi
  '';
in
testing.runTest {
  inherit hostPkgs;
  name = "status-${init}-${trial}";
  nodes.machine = { modulesPath, ... }: {
    imports = [ (modulesPath + "/profiles/minimal.nix") ];
    virtualisation = { memorySize = 1536; cores = 2; };
    system.stateVersion = "26.11";
    environment.etc = {
      "benchmark/systemctl".source = before;
      "benchmark/check.sh".source = ./check-status.sh;
      "benchmark/status.sh".source = ./status.sh;
    };
  };
  testScript = ''
    from datetime import timedelta
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("dbus.service")
    machine.sleep(timedelta(seconds=10))
    for check in ("check", "status"):
        print(machine.succeed(
            f"bash /etc/benchmark/{check}.sh /etc/benchmark/systemctl /run/current-system/sw/bin/systemctl"
        ))
    machine.shutdown()
  '';
}
