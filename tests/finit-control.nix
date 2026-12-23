# Synchronous control must include delayed readiness and stop hooks.
{
  name = "finit-control";
  nodes.machine = { lib, pkgs, ... }: {
    imports = [ ./configs/minimal-node.nix ];
    # Give the second generation a different unitc path with the same unit
    # definitions. A compiler update should leave service environments intact.
    boot.loader.grub.enable = false;
    specialisation.compiler.configuration.nixpkgs.overlays = lib.mkAfter [
      (_: prev: {
        nixithos = prev.nixithos.overrideScope (_: old: {
          unitc = old.unitc.overrideAttrs { version = "0.1.0-test"; };
        });
      })
    ];
    systemd.services.control-task.serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/touch /run/control-task";
      ExecStop = "${pkgs.coreutils}/bin/rm /run/control-task";
    };
    systemd.services.control-probe = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "all";
        ExecStart = pkgs.writeShellScript "control-probe" ''
          sleep 1
          touch /run/control-ready
          echo "control-started $$"
          echo "control-stderr $$" >&2
          systemd-notify --ready
          exec ${pkgs.coreutils}/bin/sleep infinity
        '';
        ExecStop = pkgs.writeShellScript "control-stop" ''
          sleep 2
          touch /run/control-stopped
        '';
      };
    };
  };
  testScript = ''
    from datetime import timedelta
    from hashlib import sha256

    machine.start()
    try:
        machine.wait_until_succeeds("systemctl is-active multi-user.target", timeout=45)
    except Exception:
        print(machine.succeed("initctl -j status"))
        print(machine.succeed("ps axf"))
        raise
    machine.succeed("systemctl is-active control-probe.service")
    # The producer runs its own logger. There is no separate Finit task.
    names = dict(row.split("\t") for row in machine.succeed("cat /run/units/.db/finit-names.tsv").splitlines())
    assert "control-probe" in names and "control-probe-log" not in names
    # Older databases list the logger task as a condition of the producer.
    # It must already be true if Finit reads such a database on rollback.
    legacy = sha256(b"control-probe-log").hexdigest()[:12]
    machine.succeed(f"test /run/finit/cond/usr/s{legacy} -ef /run/finit/cond/reconf")

    def check_log():
        pid = machine.succeed("systemctl show -p MainPID --value control-probe.service").strip()
        assert pid.isdigit() and int(pid) > 1, pid
        for marker in ("control-started", "control-stderr"):
            machine.wait_until_succeeds(
                f"grep -Fwq '{marker} {pid}' /var/log/s6/control-probe/current",
                timeout=timedelta(seconds=15),
            )
        return pid

    def compiler(root):
        machine.succeed(f"test -x {root}/s6-db/bin/unitc")
        return machine.succeed(f"readlink -f {root}/s6-db/bin/unitc").strip()

    with subtest("updating only the template compiler keeps active services running"):
        current = machine.succeed("readlink -f /run/current-system").strip()
        candidate = current + "/specialisation/compiler"
        assert compiler(current) != compiler(candidate)
        machine.succeed(f"test {current}/sw/bin/systemctl -ef {candidate}/sw/bin/systemctl")
        machine.succeed(f"cmp {current}/s6-db/switch.tsv {candidate}/s6-db/switch.tsv")
        running = check_log()
        machine.succeed(f"{candidate}/bin/switch-to-configuration test")
        assert compiler("/run/current-system") == compiler(candidate)
        assert check_log() == running
        machine.fail("test -e /run/control-stopped")

    with subtest("a completed manual task still runs its stop hook"):
        machine.succeed("systemctl start control-task && test -e /run/control-task")
        machine.succeed("systemctl stop control-task && test ! -e /run/control-task")
        machine.fail("systemctl is-active control-task")

    machine.succeed("systemctl stop control-probe.service && test -e /run/control-stopped")
    machine.fail("systemctl is-active control-probe.service")
    machine.succeed("systemctl start control-probe.service && systemctl is-active control-probe.service")
    pid = machine.succeed("systemctl show -p MainPID --value control-probe.service").strip()
    machine.succeed("rm /run/control-stopped && systemctl restart control-probe.service && test -e /run/control-stopped && systemctl is-active control-probe.service")
    new_pid = check_log()
    assert pid != new_pid, (pid, new_pid)
    supervisor = machine.succeed("cat /run/units/.sv/control-probe").split()[4]
    machine.succeed("systemctl try-restart control-probe.service && systemctl is-active control-probe.service")
    assert machine.succeed("cat /run/units/.sv/control-probe").split()[4] == supervisor
    restarted_pid = machine.succeed("systemctl show -p MainPID --value control-probe.service").strip()
    assert restarted_pid != new_pid and int(restarted_pid) > 1
    machine.fail("finitctl start nonexistent-unit")
    machine.fail("finitctl status nonexistent-unit")
    machine.succeed("test $(finitctl list | wc -l) -eq $(wc -l < /run/units/.db/finit-names.tsv)")
    machine.succeed("rm /run/control-stopped && finitctl stop --no-wait control-probe && test ! -e /run/control-stopped")
    machine.wait_until_succeeds("test -e /run/control-stopped")
    machine.succeed("finitctl stop control-probe && rm /run/control-ready && finitctl start control-probe && test -e /run/control-ready && systemctl is-active control-probe.service")

    with subtest("the replacement logger waits for the previous writer"):
        machine.succeed("systemctl stop control-probe.service")
        # s6-log uses a POSIX write lock. Hold a conflicting lock until the
        # service has written both lines and announced readiness.
        machine.succeed(
            "timeout 10 flock --fcntl /var/log/s6/control-probe/lock -c "
            "'touch /run/control-locked; while test -e /run/control-locked; do sleep 0.02; done' "
            "</dev/null >/dev/null 2>&1 &"
        )
        machine.wait_until_succeeds("test -e /run/control-locked", timeout=5)
        machine.succeed("systemctl start control-probe.service && systemctl is-active control-probe.service")
        machine.fail("flock --fcntl -n /var/log/s6/control-probe/lock true")
        machine.succeed("rm /run/control-locked")
        check_log()
    machine.shutdown()
  '';
}
