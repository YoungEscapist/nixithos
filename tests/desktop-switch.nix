# A package-only switch must not interrupt the desktop's system bus services.
{
  name = "desktop-switch";

  nodes.machine =
    { pkgs, lib, config, ... }:
    {
      imports = [ ./configs/minimal-node.nix ];
      virtualisation.vlans = [ ];
      virtualisation.qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      networking.useDHCP = false;
      boot.loader.grub.enable = false;
      systemd.defaultUnit = lib.mkForce "graphical.target";
      services.elogind.enable = true;
      security.polkit.enable = true;
      systemd.services.polkit.serviceConfig.ExecStartPre =
        lib.mkIf (config.nixithos.init == "dinit") (pkgs.writeShellScript "polkit-pre" ''
          if test -e /run/fail-polkit; then
            echo test-polkit-attempt >&2
            exit 1
          fi
        '');
      environment.systemPackages = [ pkgs.dbus ];
      services.accounts-daemon.enable = true;
      users.users.alice = {
        isNormalUser = true;
        password = "wonderland";
      };

      # Same limits as dms.service. The kernel rejects an infinite hard
      # limit and the user manager cannot raise its inherited one.
      systemd.user.services.open-files = {
        wantedBy = [ "default.target" ];
        serviceConfig = {
          LimitNOFILE = "16384:infinity";
          ExecStart = pkgs.writeShellScript "open-files" ''
            echo "$$" > "$XDG_RUNTIME_DIR/service-pid"
            echo "$(ulimit -Sn) $(ulimit -Hn)" > "$XDG_RUNTIME_DIR/limits"
            exec ${pkgs.coreutils}/bin/sleep infinity
          '';
        };
      };

      specialisation = {
        cli.configuration.environment.systemPackages = [
          (pkgs.writeShellScriptBin "test-cli" "echo ready")
        ];
        data.configuration.environment.systemPackages = [
          (pkgs.runCommand "desktop-data" { } ''
            mkdir -p "$out/share/polkit-1/actions" "$out/share/accountsservice/user-templates"
            cat > "$out/share/polkit-1/actions/org.example.switch.policy" <<'EOF'
            <policyconfig>
              <action id="org.example.switch">
                <description>Test policy</description>
                <message>Test policy</message>
                <defaults><allow_any>no</allow_any></defaults>
              </action>
            </policyconfig>
            EOF
            touch "$out/share/accountsservice/user-templates/switch-test"
          '')
        ];
        rules.configuration.security.polkit.extraConfig = "// changed";
        trigger.configuration.systemd.services.polkit.restartTriggers = [ "extra" ];
      };
    };

  testScript =
    { nodes, ... }:
    ''
    from datetime import timedelta

    machine.start()
    machine.wait_for_unit("graphical.target")
    services = ("accounts-daemon.service", "polkit.service")
    for service in services:
        machine.wait_for_unit(service)
    base = machine.succeed("readlink -f /run/current-system").strip()

    def plan(name: str) -> str:
        return machine.succeed(f"{base}/specialisation/{name}/bin/switch-to-configuration plan")

    def pids() -> list[int]:
        return [int(machine.succeed(f"systemctl show {s} -p MainPID --value")) for s in services]

    with subtest("real changes remain visible to the switch planner"):
        data = plan("data")
        for service in services:
            assert f"stop-start\t{service}\t" in data, data
        for name in ("rules", "trigger"):
            changes = plan(name)
            assert "polkit.service\t" in changes, changes

    with subtest("an unprivileged user outside the seat cannot claim a successful shutdown"):
        machine.fail("runuser -u alice -- systemctl --no-ask-password poweroff")
        machine.fail("runuser -u alice -- systemctl --force reboot")

    with subtest("a service started before login has no seat privileges"):
        machine.succeed("loginctl enable-linger alice")
        machine.wait_for_file("/run/user/1000/limits", timeout=timedelta(seconds=45))
        soft, hard = map(int, machine.succeed("cat /run/user/1000/limits").split())
        assert soft == 16384 and soft <= hard <= int(machine.succeed("cat /proc/sys/fs/nr_open"))
        pid = int(machine.succeed("cat /run/user/1000/service-pid"))
        scope = "/user.slice/user-1000.slice/user@1000.service"
        machine.succeed(f"grep -Fx '0::{scope}' /proc/{pid}/cgroup")
        machine.fail(f"runuser -u alice -- test -w /sys/fs/cgroup{scope}/cgroup.procs")
        check = f"pkcheck --action-id org.freedesktop.login1.reboot --process {pid}"
        assert machine.execute(check)[0] in (1, 2)

    def login(tty: str) -> None:
        machine.wait_until_tty_matches(tty, "login: ")
        machine.send_chars("alice\n")
        machine.wait_until_tty_matches(tty, "Password: ")
        machine.send_chars("wonderland\n")

    with subtest("permission follows the current seat for the same running service"):
        login("1")
        machine.wait_until_succeeds(check, timeout=30)
        # Another process of this UID outside the session and user manager
        # must still need authentication.
        machine.fail("runuser -u alice -- systemctl --no-ask-password poweroff")
        machine.send_key("alt-f2")
        machine.wait_until_tty_matches("2", "login: ")
        machine.wait_until_fails(check, timeout=15)
        assert machine.execute(check)[0] in (1, 2)
        machine.send_key("alt-f1")
        machine.wait_until_succeeds(check, timeout=15)

    with subtest("the lingering service loses permission after logout and regains it on login"):
        machine.send_chars("exit\n")
        machine.wait_until_fails("loginctl list-sessions --no-legend | grep -w alice", timeout=30)
        machine.wait_until_fails(check, timeout=15)
        assert machine.execute(check)[0] in (1, 2)
        machine.succeed(f"grep -Fx '0::{scope}' /proc/{pid}/cgroup")
        machine.send_key("alt-f2")
        login("2")
        machine.wait_until_succeeds(check, timeout=30)
        machine.succeed("loginctl disable-linger alice")

    with subtest("unsupported requests never become a local shutdown"):
        machine.fail("systemctl --dry-run reboot")
        machine.fail("systemctl --when=+15 poweroff")
        if "${nodes.machine.nixithos.init}" != "s6":
            machine.fail("shutdown -r +15")
            machine.succeed("shutdown --help | grep -q Usage")
        machine.send_chars("systemctl --dry-run reboot || touch /tmp/dry-run-rejected\n")
        machine.wait_for_file("/tmp/dry-run-rejected", timeout=timedelta(seconds=10))
        machine.send_chars("systemctl --user poweroff || touch /tmp/user-rejected\n")
        machine.wait_for_file("/tmp/user-rejected", timeout=timedelta(seconds=10))

    with subtest("installing an unrelated package preserves both processes"):
        before = pids()
        assert min(before) > 1, before
        changes = plan("cli")
        for service in services:
            assert service not in changes, changes
        machine.succeed(f"{base}/specialisation/cli/bin/switch-to-configuration test",
                        timeout=timedelta(seconds=60))
        assert machine.succeed("/run/current-system/sw/bin/test-cli").strip() == "ready"
        assert pids() == before
        machine.succeed("systemctl is-active accounts-daemon.service polkit.service")

    with subtest("switching policy and account data restarts both daemons"):
        machine.succeed(f"{base}/specialisation/data/bin/switch-to-configuration test",
                        timeout=timedelta(seconds=60))
        after = pids()
        assert min(after) > 1 and all(a != b for a, b in zip(after, before)), (before, after)
        machine.succeed("pkaction --action-id org.example.switch | grep -Fx org.example.switch")
        machine.succeed("dbus-send --system --print-reply --dest=org.freedesktop.Accounts "
                        "/org/freedesktop/Accounts org.freedesktop.Accounts.ListCachedUsers")

    if "${nodes.machine.nixithos.init}" == "dinit":
        with subtest("AccountsService cannot retry a failed polkit start during the same switch"):
            switch = f"{base}/bin/switch-to-configuration test 2>&1"
            machine.succeed("touch /run/fail-polkit")
            status, out = machine.execute(switch, timeout=timedelta(seconds=45))
            assert status == 4 and "dinit could not start polkit.service" in out, (status, out)
            assert "dinit could not start accounts-daemon.service" in out, out
            attempts = machine.succeed("grep -c test-polkit-attempt /var/log/s6/polkit/current")
            assert int(attempts) == 1, out
            machine.succeed("rm /run/fail-polkit")
            # D-Bus activation is available as soon as the switch finishes.
            machine.succeed("pkaction >/dev/null", timeout=timedelta(seconds=15))
            machine.succeed(switch, timeout=timedelta(seconds=45))
            machine.succeed("systemctl is-active accounts-daemon.service polkit.service")

    with subtest("poweroff from the active session reaches elogind and shuts down"):
        machine.send_chars("systemctl --no-ask-password --no-wall poweroff\n")
        machine.wait_for_shutdown(timeout=timedelta(seconds=45))
  '';
}
