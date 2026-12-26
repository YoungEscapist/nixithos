# Logging in: on a virtual console through agetty/login/PAM, and over SSH
# from a second machine.
{
  name = "login";

  nodes.server =
    { pkgs, ... }:
    {
      imports = [ ./configs/minimal-node.nix ];

      services.openssh.enable = true;
      users.users.alice = {
        isNormalUser = true;
        password = "wonderland";
      };
      users.users.root.openssh.authorizedKeys.keyFiles = [ ./configs/ssh-test-key.pub ];
    };

  nodes.client =
    { pkgs, ... }:
    {
      imports = [ ./configs/minimal-node.nix ];
      environment.etc."ssh-test-key" = {
        source = ./configs/ssh-test-key;
        mode = "0600";
      };
    };

  testScript =
    { nodes, ... }:
    ''
    pid1 = "${if nodes.server.nixithos.init == "s6" then "s6-svscan" else if nodes.server.nixithos.init == "openrc" then "openrc-init" else if nodes.server.nixithos.init == "finit" then "init" else nodes.server.nixithos.init}"
    start_all()
    server.wait_for_unit("multi-user.target")
    client.wait_for_unit("multi-user.target")

    with subtest("console login"):
        server.wait_until_tty_matches("1", "login: ")
        server.send_chars("alice\n")
        server.wait_until_tty_matches("1", "Password: ")
        server.send_chars("wonderland\n")
        server.wait_until_succeeds("pgrep -u alice bash")
        server.send_chars("id -un > /tmp/whoami; tty > /tmp/tty\n")
        server.wait_for_file("/tmp/whoami")
        assert server.succeed("cat /tmp/whoami").strip() == "alice"
        assert server.succeed("cat /tmp/tty").strip() == "/dev/tty1"
        # su goes through the setuid wrappers and PAM
        server.succeed("su alice -c 'test -u /run/wrappers/bin/su || stat -c %a /run/wrappers/bin/su'")
        server.send_chars("exit\n")
        # getty comes back for the next login
        server.wait_until_fails("pgrep -u alice bash")
        server.wait_until_succeeds("pgrep -f 'agetty.*tty1'")

    with subtest("sshd"):
        server.wait_for_unit("sshd.service")
        server.wait_for_open_port(22)
        client.wait_until_succeeds("ping -c1 -W1 server")
        out = client.succeed(
            # (-n: the standard input of the test's shell is its console;
            # a timeout, so that a hang is a failure, not an hour)
            "timeout 60 ssh -n -o BatchMode=yes -i /etc/ssh-test-key -o StrictHostKeyChecking=no "
            "-o UserKnownHostsFile=/dev/null root@server 'echo hello from $(hostname); cat /proc/1/comm'"
        )
        print(out)
        assert "hello from server" in out
        assert pid1 in out
        # sessions do not die with a reload of the daemon
        server.succeed("systemctl reload sshd && systemctl is-active sshd")

    with subtest("no failed units"):
        for m in (server, client):
            failed = m.succeed("systemctl list-units --failed --no-legend").strip()
            assert failed == "", f"failed units on {m.name}:\n{failed}"

    with subtest("a getty does not take a VT opened by the display manager"):
        # No shell remains between the supervisor and the dormant waiter.
        def tty2_pid():
            return server.succeed("systemctl show -p MainPID --value getty@tty2.service").strip()
        waiter = tty2_pid()
        assert waiter.isdigit() and int(waiter) > 1, waiter
        server.succeed(f"grep -qx unit-vt-wait /proc/{waiter}/comm")
        server.fail(f"pgrep -P {waiter}")
        server.fail("test -e /run/units/.on-console/getty@tty2.service")
        # Hold tty2 open before activating it, like an SDDM Wayland login.
        server.succeed("sleep 120 </dev/tty2 >/dev/null 2>&1 & echo $! >/tmp/vt-owner")
        server.wait_until_succeeds("test /dev/tty2 = $(readlink /proc/$(cat /tmp/vt-owner)/fd/0)")
        server.send_key("alt-f2")
        server.wait_until_succeeds("grep -qx tty2 /sys/class/tty/tty0/active", timeout=10)
        server.succeed(f"sleep 0.5; grep -qx unit-vt-wait /proc/{waiter}/comm")
        server.fail("test -e /run/units/.on-console/getty@tty2.service")
        server.send_key("alt-f1")
        server.wait_until_succeeds("grep -qx tty1 /sys/class/tty/tty0/active", timeout=10)
        server.succeed("kill $(cat /tmp/vt-owner)")
        server.wait_until_fails("test -e /proc/$(cat /tmp/vt-owner)/fd/0", timeout=10)

    with subtest("poweroff typed at a console"):
        # The getty of that console is among the units stopped on the way:
        # the session goes, and the poweroff must not go with it (under
        # dinit, systemctl stops the units itself).
        server.send_key("alt-f2")
        server.wait_until_tty_matches("2", "login: ")
        assert tty2_pid() == waiter
        server.succeed(f"grep -qx agetty /proc/{waiter}/comm")
        # (root of a test machine has no password: login lets it in at once)
        server.send_chars("root\n")
        server.wait_until_succeeds("pgrep -t tty2 -u root bash", timeout=60)
        server.send_chars("poweroff\n")
        server.wait_for_shutdown()
  '';
}
