# Exercise the same service lifecycle as tests.units with Rattle enabled.
{
  imports = [ ./units.nix ];
  nodes.machine.nixithos.verifiedRestart = true;
}
