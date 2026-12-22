# Same host packages, guest profile and readiness probe for upstream and all NixithOS init systems.
{
  init ? "s6",
  trial ? "1",
  sharedJournal ? false,
  dhcpWait ? null,
  runtimeDetails ? false,
  staticIPv4 ? false,
  # Run an identical probe against an earlier NixithOS source tree.
  guestSource ? ../.,
  nixpkgs ? import ../lib/nixpkgs.nix,
}:
let
  source = import ../lib/store-source.nix nixpkgs;
  lib = import "${source}/lib";
  hostPkgs = import nixpkgs { system = builtins.currentSystem; };
  testing = if init == "systemd" then import "${source}/nixos/lib/testing" { inherit lib; }
    else import (guestSource + "/lib/testing.nix") { nixpkgs = source; inherit lib init; };
in
assert !sharedJournal || init == "ninit";
assert !runtimeDetails || (builtins.elem init [ "ninit" "dinit" ] && dhcpWait == null);
assert !staticIPv4 || runtimeDetails;
assert builtins.elem dhcpWait [ null "any" "background" ];
testing.runTest {
  inherit hostPkgs;
  name = "measure-${init}-${trial}" + lib.optionalString staticIPv4 "-static"
    + lib.optionalString (dhcpWait != null) "-dhcp-${dhcpWait}";
  nodes.machine = { modulesPath, ... }: {
    imports = [ (modulesPath + "/profiles/minimal.nix") ];
    virtualisation = { memorySize = 1536; cores = 2; };
    system.stateVersion = "26.11";
  } // lib.optionalAttrs sharedJournal { nixithos.sharedJournal = true; }
    // lib.optionalAttrs (dhcpWait != null) { networking.dhcpcd.wait = dhcpWait; }
    // lib.optionalAttrs staticIPv4 {
      # A separate control for DHCP variability. Keep a working address and
      # the QEMU user network route. The default profile stays unchanged.
      networking.useDHCP = false;
      networking.interfaces.eth0 = {
        useDHCP = lib.mkForce false;
        ipv4.addresses = [ { address = "10.0.2.15"; prefixLength = 24; } ];
      };
      networking.defaultGateway = "10.0.2.2";
    };
  # A separate diagnostic. Background DHCP changes the readiness guarantee,
  # so its numbers do not belong in the standard boot comparison.
  testScript = if runtimeDetails then builtins.replaceStrings
    [ "@init@" "@network@" ] [ init (if staticIPv4 then "static" else "dhcp") ]
    (builtins.readFile ./runtime.py)
  else if dhcpWait != null then ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    boot = machine.succeed("cut -d' ' -f1 /proc/uptime").strip()
    network = (
        "ip -o -4 addr show dev eth0 scope global | grep -q ' inet ' && "
        "ip -4 route show default dev eth0 | grep -q '^default '"
    )
    at_target = machine.execute(network)[0] == 0
    if not at_target:
        machine.wait_until_succeeds(network, timeout=45)
    connected = machine.succeed("cut -d' ' -f1 /proc/uptime").strip()
    machine.succeed("systemctl is-active dhcpcd.service")
    print(f"NIXITH_DHCP ${init} ${trial} ${dhcpWait} {boot} {int(at_target)} {connected}")
    machine.shutdown()
  '' else ''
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
