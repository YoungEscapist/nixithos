# Observe the real framebuffer across switch_root, before PID 1 starts
# the services. Only the test guest waits for the screenshot.
{
  name = "boot-splash";

  nodes.machine =
    { lib, pkgs, ... }:
    {
      imports = [ ./configs/minimal-node.nix ];
      nixithos.bootSplash.enable = true;
      networking.useDHCP = false;
      # A non-default font makes a lost console setup visible after KD_GRAPHICS.
      console.font = "ter-v24n";
      console.packages = [ pkgs.terminus_font ];
      environment.systemPackages = [ pkgs.kbd ];
      # Test machines default to loglevel=7, which masks deferred fbcon
      # takeover by writing kernel messages to the screen.
      boot.consoleLogLevel = lib.mkOverride 1 3;
      virtualisation.useEFIBoot = lib.mkIf pkgs.stdenv.hostPlatform.isx86 true;
      virtualisation.qemu.options = lib.optional pkgs.stdenv.hostPlatform.isx86 "-vga virtio";
      boot.initrd.kernelModules = [ "virtio_gpu" ];
      boot.postBootCommands = ''
        sleep 2
        if test -s /run/nixith-splash; then
          touch /tmp/shared/shown
          for i in {1..300}; do
            if ! test -e /run/nixith-splash; then
              touch /run/splash-dismissed
              break
            fi
            test -e /tmp/shared/shown || break
            sleep 0.05
          done
        fi
      '';
    };

  extraPythonPackages = ps: [ ps.pillow ];
  testScript = ''
    from datetime import timedelta
    from PIL import Image

    def start_with_splash() -> None:
        machine.start()
        marker = machine.shared_dir / "shown"
        retry(lambda _: marker.exists(), timeout=timedelta(seconds=30))

    def check_console_font() -> None:
        # The 12x24 Terminus font includes Cyrillic. Check the first VT, not
        # only the other consoles that remained in text mode throughout boot.
        font = machine.succeed("showconsolefont -i -C /dev/tty1").strip()
        assert font == "12x24x512", font
        machine.succeed("test ! -e /run/nixith-splash-font")

    with subtest("the snowflake survives switch_root and yields to login"):
        start_with_splash()
        machine.screenshot("snowflake")
        with Image.open(machine.out_dir / "snowflake.png") as screen:
            w, h = screen.size
            box = screen.convert("L").point(lambda p: 255 if p > 100 else 0).getbbox()
            assert box is not None, "blank screen"
            l, t, r, b = box
            assert abs(l + r - w) < 5 and abs(t + b - h) < 5, box
            assert 0.24 < (r - l) / min(w, h) < 0.33, box
            assert 0.24 < (b - t) / min(w, h) < 0.33, box
        (machine.shared_dir / "shown").unlink()
        machine.wait_until_tty_matches("1", "login: ")
        check_console_font()
        machine.succeed("test ! -e /run/nixith-splash && ! pgrep -x nixith-splash")
        machine.screenshot("login")
        machine.send_chars("root\n")
        machine.wait_until_succeeds("pgrep -t tty1 -x bash")
        machine.send_chars("tty > /tmp/terminal\n")
        machine.wait_until_succeeds("grep -qx /dev/tty1 /tmp/terminal")
        machine.shutdown()

    with subtest("Esc releases tty1 while boot is still in progress"):
        start_with_splash()
        machine.send_key("esc")
        machine.wait_until_tty_matches("1", "login: ")
        check_console_font()
        machine.succeed("test -e /run/splash-dismissed")
        machine.succeed("test ! -e /run/nixith-splash && ! pgrep -x nixith-splash")
        machine.shutdown()
  '';
}
