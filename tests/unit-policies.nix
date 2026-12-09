{ pkgs, ... }:
let
  netProbe = pkgs.writeText "unit-policy-network.py" ''
    import socket

    for family, host, port in [(socket.AF_INET, "127.0.0.1", 17461),
                               (socket.AF_INET6, "::1", 17461)]:
        with socket.socket(family) as sock:
            sock.settimeout(2)
            sock.connect((host, port))
            assert sock.recv(2) == b"ok"
    with socket.socket() as sock:
        sock.settimeout(1)
        try:
            sock.connect(("127.0.0.2", 17461))
        except OSError:
            pass
        else:
            raise AssertionError("connected to an address denied by the cgroup policy")
  '';
  server = pkgs.writeText "unit-policy-server.py" ''
    import selectors
    import socket
    selector = selectors.DefaultSelector()
    for family, host in [(socket.AF_INET, "127.0.0.1"), (socket.AF_INET, "127.0.0.2"),
                         (socket.AF_INET6, "::1")]:
        sock = socket.socket(family)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind((host, 17461))
        sock.listen()
        selector.register(sock, selectors.EVENT_READ)
    while True:
        for key, _ in selector.select():
            conn, peer = key.fileobj.accept()
            with conn:
                conn.sendall(b"ok")
  '';
  deviceProbe = pkgs.writeText "unit-policy-device.py" ''
    import errno
    import os
    os.close(os.open("/dev/null", os.O_RDONLY))
    for path, mode in [("/dev/null", os.O_WRONLY), ("/dev/zero", os.O_RDONLY)]:
        try:
            os.close(os.open(path, mode))
        except OSError as error:
            assert error.errno == errno.EPERM, error
        else:
            raise AssertionError(f"opened a denied device: {path} (mode {mode})")
  '';
  nsProbe = pkgs.writeShellScript "unit-policy-userns" ''
    set -eu
    test "$(id -u)" = 1234
    test "$(id -g)" = 1234
    test "$(readlink /proc/self/ns/user)" != "$(readlink /proc/1/ns/user)"
    test "$(${pkgs.gawk}/bin/awk '{ print $1, $2, $3 }' /proc/self/uid_map)" = $'0 0 1\n1234 1234 1'
    test "$(cat /proc/self/setgroups)" = deny
  '';
  nsIdentityProbe = pkgs.writeShellScript "unit-policy-userns-identity" ''
    set -eu
    test "$(readlink /proc/self/ns/user)" != "$(readlink /proc/1/ns/user)"
    for map in uid_map gid_map; do
      test "$(${pkgs.gawk}/bin/awk '{ print $1, $2, $3 }' "/proc/self/$map")" = "0 0 $1"
    done
    test "$(cat /proc/self/setgroups)" = "$2"
  '';
  socketProbe = pkgs.writeText "socket-instance.py" ''
    import os
    import socket
    import sys

    if sys.argv[1] == "accept":
        with socket.socket(fileno=0) as connection:
            connection.sendall(b"accepted\n")
    else:
        assert os.environ["LISTEN_FDS"] == "1"
        assert int(os.environ["LISTEN_PID"]) == os.getpid()
        assert os.environ["LISTEN_FDNAMES"] == "listener"
        with socket.socket(fileno=3) as listener:
            connection, _ = listener.accept()
            with connection:
                connection.sendall(b"listening\n")
  '';
in
{
  name = "unit-policies";
  nodes.machine = {
    users.users.policy-test = { isSystemUser = true; uid = 1234; group = "policy-test"; };
    users.groups.policy-test.gid = 1234;
    virtualisation.fileSystems."/mnt/lazy-test" = {
      device = "/etc";
      fsType = "none";
      options = [ "bind" "x-systemd.automount" "x-systemd.idle-timeout=2s" ];
    };
    systemd.services = {
      policy-server = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${server}";
      };
      policy-network.serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.python3}/bin/python3 ${netProbe}";
        IPAddressDeny = "any";
        IPAddressAllow = [ "127.0.0.1/32" "::1/128" ];
      };
      policy-device.serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.python3}/bin/python3 ${deviceProbe}";
        DevicePolicy = "strict";
        DeviceAllow = [ "/dev/null r" ];
      };
      policy-userns.serviceConfig = {
        Type = "oneshot";
        ExecStart = nsProbe;
        User = "policy-test";
        PrivateUsers = true;
      };
      policy-userns-identity.serviceConfig = {
        Type = "oneshot";
        ExecStart = "${nsIdentityProbe} 65536 deny";
        PrivateUsers = "identity";
      };
      policy-userns-full.serviceConfig = {
        Type = "oneshot";
        ExecStart = "${nsIdentityProbe} 4294967295 allow";
        PrivateUsers = "full";
      };
      "template-marker@".serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.coreutils}/bin/touch /run/template-%i";
        ExecStop = "${pkgs.coreutils}/bin/rm /run/template-%i";
      };
      "template-worker@" = {
        requires = [ "template-marker@%i.service" ];
        after = [ "template-marker@%i.service" ];
        serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
      };
      "template-listener@".serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${socketProbe} listen";
      "template-accept@".serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${socketProbe} accept";
        StandardInput = "socket";
      };
    };
    systemd.sockets = {
      "template-listener@".socketConfig = {
        ListenStream = "/run/template-listener-%i.sock";
        FileDescriptorName = "listener";
        RemoveOnStop = true;
      };
      "template-accept@".socketConfig = {
        ListenStream = "/run/template-accept-%i.sock";
        Accept = true;
        RemoveOnStop = true;
      };
    };
  };
  testScript = ''
    start_all()
    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("test ! -e /run/units/.booting", timeout=60)
    machine.wait_for_open_port(17461)
    with subtest("cgroup network policy"):
        status, _ = machine.execute("systemctl start policy-network.service")
        if status != 0:
            print(machine.succeed("journalctl -u policy-network.service"))
        assert status == 0
    machine.succeed("systemctl start policy-device.service")
    machine.succeed("systemctl start policy-userns.service")
    machine.succeed("systemctl start policy-userns-identity.service policy-userns-full.service")
    machine.wait_for_unit(r"mnt-lazy\x2dtest.automount")
    mount_types = "findmnt --noheadings --raw --nocanonicalize -M /mnt/lazy-test -o FSTYPE"
    machine.succeed(f'test "$({mount_types})" = autofs')
    machine.succeed(f"timeout 15 cat /mnt/lazy-test/os-release && {mount_types} | grep -v -x autofs")
    machine.wait_until_succeeds(f'test "$({mount_types})" = autofs', timeout=30)
    machine.succeed(r"timeout 10 systemctl stop 'mnt-lazy\x2dtest.automount'")
    machine.fail(mount_types)
    instance = r"template-worker@sample\x2dname.service"
    marker = r"template-marker@sample\x2dname.service"
    machine.fail(f"systemctl is-active '{instance}'")
    machine.succeed(f"timeout 40 systemctl start '{instance}'")
    machine.succeed(f"systemctl is-active '{instance}' '{marker}'")
    machine.succeed(r"test -f '/run/template-sample\x2dname'")
    machine.succeed(f"timeout 40 systemctl restart '{instance}'")
    machine.succeed(f"timeout 40 systemctl stop '{instance}' '{marker}'")
    machine.fail(f"systemctl is-active '{instance}'")
    machine.succeed(r"test ! -f '/run/template-sample\x2dname'")
    for mode, expected in [("listener", "listening"), ("accept", "accepted")]:
        name = f"template-{mode}@fresh.socket"
        path = f"/run/template-{mode}-fresh.sock"
        machine.fail(f"systemctl is-active {name}")
        machine.succeed(f"timeout 40 systemctl start {name}")
        machine.succeed(f"timeout 40 nc -U {path} | grep -Fx {expected}")
        machine.succeed(f"timeout 40 nc -U {path} | grep -Fx {expected}")
        machine.succeed(f"timeout 40 systemctl restart {name}")
        machine.succeed(f"timeout 40 nc -U {path} | grep -Fx {expected}")
        machine.succeed(f"timeout 40 systemctl stop {name}")
        machine.succeed(f"test ! -S {path}")
  '';
}
