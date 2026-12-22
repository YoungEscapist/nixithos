{
  name = "ninit-journal";
  nodes.machine = {
    imports = [ ./configs/minimal-node.nix ];
    nixithos.sharedJournal = true;
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("ninitctl status ninit-journal | grep 'State: started'")
    machine.succeed("test -S /run/ninit-journal")
    machine.succeed("logger -t ninit-test message-from-shared-journal")
    machine.wait_until_succeeds("journalctl -u systemd-journald | grep -q message-from-shared-journal")
    machine.fail("pgrep -f '[s]6-log .*/var/log/s6/syslogd'")
    machine.succeed("systemctl restart systemd-journald")
    machine.succeed("logger -t ninit-test after-restart")
    machine.wait_until_succeeds("grep -q after-restart /var/log/s6/syslogd/current")
    machine.shutdown()
  '';
}
