# Same host packages, guest profile and readiness probe for all six systems.
{ init ? "s6", trial ? "1", nixpkgs ? import ../lib/nixpkgs.nix }:
let
  lib = import "${nixpkgs}/lib";
  hostPkgs = import nixpkgs { system = builtins.currentSystem; };
  testing = if init == "systemd" then import "${nixpkgs}/nixos/lib/testing" { inherit lib; }
    else import ../lib/testing.nix { inherit nixpkgs lib init; };
in
testing.runTest {
  inherit hostPkgs;
  name = "measure-${init}-${trial}";
  nodes.machine = { modulesPath, ... }: {
    imports = [ (modulesPath + "/profiles/minimal.nix") ];
    virtualisation = { memorySize = 1536; cores = 2; };
    system.stateVersion = "26.11";
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    boot = machine.succeed("cut -d' ' -f1 /proc/uptime").strip()
    machine.sleep(10)
    memory = machine.succeed("awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {print t-$2}' /proc/meminfo").strip()
    tasks = machine.succeed("set -- /proc/[0-9]*; echo $#").strip()
    print(f"NIXITH_RESULT ${init} ${trial} {boot} {memory} {tasks}")
    machine.shutdown()
  '';
}
