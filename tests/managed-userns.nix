{ pkgs, ... }:
let
  probe = pkgs.writeShellScript "managed-userns-probe" ''
    set -eu
    test "$(id -u)" = 0
    test "$(id -g)" = 0
    if touch /run/managed-userns-world/written; then
      exit 1
    fi
    ${pkgs.gawk}/bin/awk '
      NR == 1 { if ($1 != 0 || $2 < 65536 || $3 != 65536) exit 1; print $2; }
      END { if (NR != 1) exit 1; }
    ' /proc/self/uid_map
    sleep infinity
  '';
in
{
  name = "managed-userns";
  nodes.machine = { lib, ... }: {
    s6.systemdPackages = lib.mkForce "keep";
    nixithos.hardening.managedUsers.enable = true;
    systemd.tmpfiles.rules = [ "d /run/managed-userns-world 0777 root root -" ];
    systemd.services = lib.genAttrs [ "managed-one" "managed-two" ] (name: {
      serviceConfig = {
        PrivateUsers = "managed";
        StandardOutput = "file:/run/${name}.map";
        StandardError = "file:/run/${name}.error";
        ExecStart = probe;
      };
    });
  };
  testScript = ''
    from datetime import timedelta

    start_all()
    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("test ! -e /run/units/.booting", timeout=timedelta(seconds=60))
    machine.succeed("timeout 140 systemctl start managed-one managed-two")
    try:
        machine.wait_until_succeeds("grep -Exq '[0-9]+' /run/managed-one.map && grep -Exq '[0-9]+' /run/managed-two.map", timeout=timedelta(seconds=140))
    except Exception:
        print(machine.execute("cat /run/managed-one.error /run/managed-two.error"))
        raise
    machine.succeed("test \"$(cat /run/managed-one.map)\" != \"$(cat /run/managed-two.map)\"")
    machine.succeed("test ! -e /run/managed-userns-world/written")
    machine.succeed("systemctl is-active --quiet managed-one")
    machine.succeed("systemctl is-active --quiet managed-two")
    machine.succeed("systemctl stop managed-one managed-two")
  '';
}
