# Exercise the real console -> sudo PTY -> framebuffer path of the live ISO.
# The terminal-only dry runs cannot tell a photo from a grid of colour cells.
{
  name = "installer-previews";
  nodes.machine = { pkgs, lib, ... }: {
    imports = [ ./configs/minimal-node.nix ];
    networking.useDHCP = false;
    virtualisation = {
      vlans = [ ];
      qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      qemu.options = lib.optionals pkgs.stdenv.hostPlatform.isx86 [
        "-vga none"
        "-device virtio-vga,xres=1280,yres=800"
      ];
      resolution = { x = 1280; y = 800; };
      memorySize = 2048;
    };
    boot.initrd.kernelModules = [ "virtio_gpu" ];
    boot.consoleLogLevel = lib.mkOverride 1 3;
    console.font = "nixith-8x16";
    console.packages = [ pkgs.nixithos.consoleFont pkgs.terminus_font ];
    console.earlySetup = true;
    nixithos.branding.fastfetch.install = true;
    users.users.demo = { isNormalUser = true; extraGroups = [ "wheel" ]; };
    security.sudo.wheelNeedsPassword = false;
    services.getty.autologinUser = "demo";
    environment.systemPackages = [ pkgs.nixithos.installer ];
    environment.loginShellInit = ''
      if [ "$(tty)" = /dev/tty1 ] && [ "$(id -un)" = demo ]; then
        sudo nixith-installer --dry --firmware=uefi
      fi
    '';
  };

  extraPythonPackages = ps: [ ps.pillow ];
  testScript = ''
    from datetime import timedelta
    from PIL import Image

    def wait_for(text: str) -> None:
        machine.wait_until_tty_matches("1", text, timeout=timedelta(seconds=45))

    def photo(name: str, left: bool = False) -> bool:
        machine.screenshot(name)
        with Image.open(machine.out_dir / (name + ".png")) as screen:
            w, h = screen.size
            x = w // 5 if left else w * 3 // 4
            region = screen.crop((x - w // 10, h // 4, x + w // 10, h // 2))
            return region.getcolors(256) is None

    machine.start()
    wait_for("Choose the installer language")
    machine.screenshot("welcome")
    for page in ("Partitioning starts", "Live network settings", "musl", "Type a city",
                 "System locale", "Console and desktop keymap", "Leave the login empty"):
        machine.send_key("ret")
        wait_for(page)
    machine.send_chars("Demo User\n")
    wait_for("Leave the two root fields empty")
    machine.send_chars("fixture")
    machine.send_key("tab")
    machine.send_chars("fixture\n")
    wait_for("Base packages")
    machine.send_key("ret")
    wait_for("F3 Preview")
    machine.send_key("down")
    wait_for("Super.A opens")
    retry(lambda _: photo("desktop"), timeout=timedelta(seconds=15))
    machine.send_key("f3")
    wait_for("Close preview")
    retry(lambda _: photo("fullscreen", left=True), timeout=timedelta(seconds=15))
    machine.send_key("esc")
    wait_for("F3 Preview")
    machine.send_key("ret")
    wait_for("SDDM")
    machine.send_key("down")
    machine.send_key("down")
    wait_for("Wayland")
    retry(lambda _: photo("sddm"), timeout=timedelta(seconds=15))
    machine.send_key("ret")
    wait_for("Nushell")
    retry(lambda _: photo("shell"), timeout=timedelta(seconds=15))

    # The init marks include monochrome line art. Check the lit pixels in
    # the preview pane and make sure changing rows also changes the mark.
    marks = set()

    def logo(name: str) -> bool:
        machine.screenshot(name)
        with Image.open(machine.out_dir / (name + ".png")) as screen:
            w, h = screen.size
            if name == "ninit-zoom":
                # QMP can capture a partly flushed framebuffer as soon as the
                # footer appears. Require the complete, centred snowflake.
                canvas = screen.crop((0, 0, w, h * 9 // 10))
                bounds = canvas.convert("L").point(lambda x: 255 if x >= 60 else 0).getbbox()
                if not bounds:
                    return False
                x1, y1, x2, y2 = bounds
                return (
                    abs(x1 + x2 - w) < w // 50 and
                    abs(y1 + y2 - h * 49 // 50) < h // 50 and
                    y2 - y1 > h // 2 and
                    0.8 < (x2 - x1) / (y2 - y1) < 0.95
                )
            pane = screen.crop((w * 2 // 5, h // 8, w * 19 // 20, h // 2))
            mask = pane.convert("L").point(lambda x: 255 if x >= 60 else 0)
            if mask.histogram()[255] < pane.width * pane.height // 50:
                return False
            signature = mask.resize((40, 20)).tobytes()
            if signature in marks:
                return False
            marks.add(signature)
            return True

    machine.send_key("ret")
    wait_for("UEFI boot menu")
    machine.send_key("down")
    machine.send_key("down")
    wait_for("most widespread")
    machine.send_key("f3")
    wait_for("Close preview")

    def grub_menu() -> bool:
        machine.screenshot("grub-zoom")
        with Image.open(machine.out_dir / "grub-zoom.png") as screen:
            w, h = screen.size
            # The snowflake sits above the menu. A black pane or the small
            # preview from the previous page must not satisfy this check.
            mark = screen.crop((w // 3, h // 10, 2 * w // 3, h // 2)).convert("L")
            bounds = mark.point(lambda x: 255 if x >= 90 else 0).getbbox()
            if not bounds:
                return False
            x1, y1, x2, y2 = bounds
            return abs(x1 + x2 - mark.width) < w // 20 and y2 - y1 > h // 4

    retry(lambda _: grub_menu(), timeout=timedelta(seconds=15))
    machine.send_key("esc")
    wait_for("F3 Preview")
    machine.send_key("home")
    wait_for("UEFI boot menu")
    for page in ("LTS", "F3 Logo"):
        machine.send_key("ret")
        wait_for(page)
    for index, (name, detail) in enumerate((
        ("s6", "s6-linux-init"), ("dinit", "dinit as PID"),
        ("runit", "runit as PID"), ("openrc", "OpenRC as PID"),
        ("finit", "Finit manages"), ("ninit", "Rust PID 1"),
    )):
        if index:
            machine.send_key("down")
        wait_for(detail)
        retry(lambda _: logo("init-" + name), timeout=timedelta(seconds=15))
    machine.send_key("f3")
    wait_for("Close preview")
    retry(lambda _: logo("ninit-zoom"), timeout=timedelta(seconds=15))
    machine.send_key("ret")
    wait_for("Rust PID 1")
    with subtest("F2 console renders the ASCII snowflake"):
        # Check the image on the actual text console, including the thin
        # strokes of the terminal logo, its margins and the two tips.
        machine.send_key("f2")
        wait_for("root@")
        machine.send_chars("clear; fastfetch --pipe -s break; touch /tmp/fetch-done\n")
        machine.wait_until_succeeds("test -e /tmp/fetch-done")
        rows = machine.succeed("cat /etc/nixithos/logo.txt").splitlines()
        cols = max(map(len, rows))

        def snowflake() -> bool:
            machine.screenshot("fastfetch")
            with Image.open(machine.out_dir / "fastfetch.png") as screen:
                # One line of padding precedes the logo. Each non-space
                # character in an 8x16 cell must light at least one pixel.
                pixels = screen.convert("L").crop((0, 16, cols * 8, 16 + len(rows) * 16))
                return all(
                    (pixels.crop((8*x, 16*y, 8*x+8, 16*y+16)).getbbox() is not None)
                    == (c != " ")
                    for y, row in enumerate(rows)
                    for x, c in enumerate(row.ljust(cols))
                )

        retry(lambda _: snowflake(), timeout=timedelta(seconds=10))
        machine.send_chars("exit\n")
        wait_for("Rust PID 1")
    machine.shutdown()
  '';
}
