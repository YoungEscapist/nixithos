# Delay inspection of a READY message without touching the service manager.
{ nixpkgs, system }:
let
  pkgs = import nixpkgs {
    inherit system;
    overlays = [ (import ../pkgs/overlay.nix) ];
  };
  shim = pkgs.nixithos.systemdShim.override { elogind = null; };
in
pkgs.runCommand "nixith-notify-ready" { } ''
  ${pkgs.python3}/bin/python3 - ${pkgs.nixithos.unitTools}/bin/unit-sdnotify \
    ${shim}/bin/systemd-notify <<'PY'
  import array
  import os
  import socket
  import subprocess
  import sys
  import time

  sender, shim = sys.argv[1:]
  receiver = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
  receiver.settimeout(3)
  os.environ["NOTIFY_SOCKET"] = os.path.abspath("notify")
  receiver.bind(os.environ["NOTIFY_SOCKET"])

  def barrier(command):
      process = subprocess.Popen(command)
      assert receiver.recv(4096) == b"READY=1\n"
      writer = array.array("i")
      msg, control, _, _ = receiver.recvmsg(4096, socket.CMSG_SPACE(writer.itemsize))
      assert msg == b"BARRIER=1"
      [(level, kind, data)] = control
      assert (level, kind) == (socket.SOL_SOCKET, socket.SCM_RIGHTS)
      writer.frombytes(data)
      assert len(writer) == 1
      try:
          time.sleep(0.05)
          assert process.poll() is None
      finally:
          os.close(writer[0])
      assert process.wait(timeout=3) == 0

  barrier([sender, "--wait", "READY=1"])
  if os.getuid() != 0:
      barrier([shim, "--ready"])
  for args, expected in [
      (["--no-block", "--ready"], b"READY=1\n"),
      (["--status=running"], b"STATUS=running\n"),
  ]:
      subprocess.run([shim, *args], timeout=3, check=True)
      assert receiver.recv(4096) == expected
  receiver.setblocking(False)
  try:
      receiver.recv(4096)
  except BlockingIOError:
      pass
  else:
      raise AssertionError("unexpected barrier")
  print("PASS readiness barrier and nonblocking notifications")
  PY
  touch "$out"
''
