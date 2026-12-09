{
  name = "declarative-containers";
  nodes.machine = { lib, ... }: {
    s6.systemdPackages = lib.mkForce "keep";
    containers.smoke = {
      autoStart = true;
      timeoutStartSec = "120s";
      config = {
        system.stateVersion = "26.11";
        environment.etc."container-proof".text = "running inside the guest";
      };
    };
  };
  testScript = ''
    start_all()
    machine.wait_for_unit("container@smoke.service")
    machine.succeed("nixos-container status smoke | grep -x up")
    machine.succeed("nixos-container run smoke -- cat /etc/container-proof | grep -x 'running inside the guest'")
    machine.succeed("test ! -e /etc/container-proof")
    machine.succeed("nixos-container stop smoke")
    machine.succeed("nixos-container status smoke | grep -x down")
    machine.succeed("nixos-container start smoke")
    machine.succeed("nixos-container run smoke -- cat /etc/container-proof")
  '';
}
