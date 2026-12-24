import codecs
import fcntl
import json
import os
import pathlib
import pty
import re
import select
import struct
import subprocess
import sys
import tempfile
import termios
import time


class Terminal:
    """Track visible cells across ratatui's cursor moves and partial redraws."""

    def __init__(self, rows, columns):
        self.rows = rows
        self.columns = columns
        self.screen = [[" "] * columns for _ in range(rows)]
        self.row = self.column = 0
        self.pending = ""
        self.decode = codecs.getincrementaldecoder("utf-8")()

    def feed(self, chunk):
        self.pending += self.decode.decode(chunk)
        i = 0
        while i < len(self.pending):
            char = self.pending[i]
            i += 1
            if char == "\x1b":
                sequence = re.match(r"\[([0-9;?]*)([a-zA-Z])", self.pending[i:])
                if sequence is None:
                    i -= 1
                    break
                i += len(sequence[0])
                fields, action = sequence.groups()
                if action == "H":
                    row, col = (fields.split(";") + ["", ""])[:2]
                    self.row = int(row or 1) - 1
                    self.column = int(col or 1) - 1
                elif action == "J" and fields == "2":
                    self.screen = [[" "] * self.columns for _ in range(self.rows)]
            elif char == "\r":
                self.column = 0
            elif char == "\n":
                self.row += 1
            elif 0 <= self.row < self.rows and 0 <= self.column < self.columns:
                self.screen[self.row][self.column] = char
                self.column += 1

        self.pending = self.pending[i:]

    @property
    def display(self):
        return ["".join(row) for row in self.screen]


def install_plan(binary, directory, unstable=False, musl=False, profile=None, subset=False,
                 layout="erase", height=35, width=120, bios=False):
    if not musl:
        channel = "UNSTABLE" if unstable else "STABLE"
        versions = json.loads(os.environ["NIXITH_VERSIONS_" + channel])
        plasma = f"KDE Plasma {versions['plasma']}"
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, 0, 0))
    tty_before = termios.tcgetattr(slave)
    env = {**os.environ, "LANG": "C.UTF-8", "TERM": "xterm-256color", "TMPDIR": directory}
    firmware = "bios" if bios else "uefi"
    process = subprocess.Popen(
        [binary, "--dry", f"--firmware={firmware}"], stdin=slave, stdout=slave, stderr=slave, env=env
    )
    output = bytearray()
    terminal = Terminal(height, width)

    def wait_for(text):
        until = time.monotonic() + 15
        while time.monotonic() < until:
            if any(text in line for line in terminal.display):
                return
            if select.select([master], [], [], 0.1)[0]:
                chunk = os.read(master, 65536)
                output.extend(chunk)
                terminal.feed(chunk)
            elif process.poll() is not None:
                break
        displayed = "\n".join(line.rstrip() for line in terminal.display)
        raise AssertionError(f"Missing {text!r}. Last screen:\n{displayed}")

    def press(keys=b"\r"):
        os.write(master, keys)

    try:
        wait_for("Choose the installer language")
        press()
        wait_for("Partitioning starts")
        press()
        wait_for("Live network settings")
        press()
        # Only UEFI offers a choice of userspace. BIOS continues to the time zone.
        if not bios:
            wait_for("musl + BusyBox")
        if musl:
            press(b"\x1b[B\r")
            wait_for("Leave the login empty")
            assert not any("Automatic login" in row for row in terminal.display)
            press(b"\x1b")
            wait_for("musl + BusyBox")
            press(b"\x1b[A\r")
            wait_for("Type a city name")
            press(b"\x1b")
            wait_for("musl + BusyBox")
            press(b"\x1b[B\r")
        else:
            if not bios:
                press()
            wait_for("Type a city name")
            press()
            wait_for("System locale")
            press()
            wait_for("Console and desktop keymap")
            press()
        wait_for("Leave the login empty")
        press(b"Test User\r")
        wait_for("Leave the two root fields empty")
        press(b"test-user-pass\ttest-user-pass\r")
        if not musl:
            wait_for("Base packages")
            wait_for("26.11 Zokor (stable)")
            wait_for("27.05")
            wait_for("(unstable)")
            press(b"\x1b[B\r" if unstable else b"\r")
            wait_for("No desktop")
            for label in (
                f"IWC {versions['iwc']} + Caelestia {versions['caelestia']}",
                f"GNOME {versions['gnome']}", plasma, f"Hyprland {versions['hyprland']}",
                f"niri {versions['niri']}", f"DWR Rattle {versions['dwr']}",
            ):
                wait_for(label)
            assert sum(f"IWC {versions['iwc']}" in row for row in terminal.display) == 2
            if layout == "split":
                wait_for("F3 Preview")
                wait_for("F2 Shell")
                press(b"\x1bOR")
                wait_for("Close preview")
                press(b"\x1b")
                wait_for("F3 Preview")
                wait_for("No desktop")
            if unstable:
                press(b"\x1b[B" * 3 + b"\r")
                wait_for("greetd (tuigreet)")
                wait_for("SDDM")
                press(b"\x1b[B\x1b[B\r" if subset else b"\r")
            else:
                press(b"\x1b[F\r")
            wait_for("Nushell")
            press()
            if bios:
                wait_for("BIOS mode")
                wait_for("GRUB")
            else:
                wait_for("UEFI boot menu")
                assert any("rEFInd" in row for row in terminal.display) == (not unstable)
            if bios or layout == "split":
                wait_for("F3 Preview")
                press(b"\x1bOR")
                wait_for("Close preview")
                press(b"\x1b")
                wait_for("F3 Preview")
            press()
            lts = f"Linux {versions['linuxPackages']} LTS"
            wait_for(lts)
            wait_for(f"Linux {versions['linuxPackages_latest']}")
            newest = "linuxPackages_7_4" if versions["linuxPackages_7_4"] else "linuxPackages_latest"
            kernel = f"Linux {versions[newest]}"
            wait_for(kernel)
            press(b"\x1b[B\r" if unstable else b"\r")
            wait_for("Finit")
            wait_for("ninit")
            wait_for("F3 Logo")
            if layout == "split":
                press(b"\x1b[F")
                wait_for("Rust PID 1")
                press(b"\x1bOR")
                wait_for("Close preview")
                press()
                wait_for("Rust PID 1")
                press(b"\x1b[H")
                wait_for("s6-linux-init")
            press()
            wait_for("Allow unfree packages")
            press()
            wait_for("No extra profile")
            wait_for("developer")
            wait_for("cybersecurity")
            if profile:
                rows = terminal.display
                first = next(i for i, row in enumerate(rows) if "No extra profile" in row)
                target = next(i for i, row in enumerate(rows) if profile in row.lower())
                press(b"\x1b[B" * (target - first))
                wait_for({"developer": "GNU Make",
                          "cybersecurity": "Incident response"}[profile])
            press()
            if profile == "cybersecurity":
                wait_for("cybersecurity")
                wait_for("Tools 75/75")
                wait_for("getfacl")
                press(b"a\r")
                wait_for("Select at least one group")
                if subset:
                    press(b" \x1b[F ")
                    wait_for("Tools 13/75")
                    wait_for("pidstat")
                else:
                    # Esc discards unconfirmed changes and returns to the profile picker.
                    press(b"\x1b")
                    wait_for("No extra profile")
                    press()
                    wait_for("Tools 75/75")
                press()
        wait_for("Simulated disk")
        if musl:
            press(b"\x1b[F\r")
            wait_for("Limine UEFI")
        else:
            press(b"\x1b[F\x1b[A\r")
            wait_for("Use entire disk")
            if layout == "split":
                press(b"\x1b[B\r")
                wait_for("Use this layout")
                press()
                wait_for("Ctrl+U")
                press(b"*\r")
                wait_for("Only one partition")
                press(b"\r\x15" + b"8\t\x1b[C\r")
                wait_for("8 GiB")
                press(b"\x1b[B\r10\r")
                wait_for("10 GiB")
                press(b"\x1b[B\r512M\r")
                wait_for("512 MiB")
                press(b"\x1b[F\r")
            elif layout == "existing":
                press(b"\x1b[F\r")
                wait_for("Use these partitions")
                press(b"\x1b[F\r")
                wait_for("Choose both / and /boot")
                press(b"\r\x1b[H\r\x1b[B\r")
                wait_for("/boot · keep contents")
                press(b"\x1b[B\r\x1b[B\x1b[B\r")
                wait_for("/ · format btrfs")
                press(b"\x1b[B\r\x1b[B\r")
                wait_for("Already assigned")
                press(b"\r\r" + b"\x1b[B" * 3 + b"\r")
                wait_for("/home · keep contents")
                press(b"\x1b[F\r")
            else:
                press()
                wait_for("btrfs")
                press(b"\x1b[B\r")
                if not bios:
                    wait_for("Encrypt the system partition")
                    press(b"\x1b[B\r")
                    wait_for("Enter this passphrase at boot")
                    press()
                    wait_for("Enter a passphrase.")
                    press(b"test-disk-key\twrong-luks-key\r")
                    wait_for("The passphrases differ.")
                    press(b"\x7f" * len("wrong-luks-key") + b"test-disk-key\r")
        wait_for("Review confirmation")
        if layout == "split":
            wait_for("swap · 512 MiB")
        if not musl:
            dm = "SDDM" if subset else "ly"
            wait_for(f"{plasma} / {dm}" if unstable else "No desktop / Console login")
            loader = "GRUB (BIOS)" if bios else "systemd-boot"
            if width < 80:
                # The loader may wrap onto the next line.
                wait_for(kernel if unstable else lts)
                wait_for(loader)
            else:
                wait_for(f"{kernel if unstable else lts} / {loader}")
            if profile == "cybersecurity":
                wait_for("cybersecurity · 13 (access, system)" if subset else "cybersecurity · 75")
        press()
        wait_for("Run the dry installation plan?")
        press(b"\x1b[B\r")
        wait_for("The installation plan is in")
        press()
        assert process.wait(timeout=10) == 0
        assert termios.tcgetattr(slave) == tty_before, "The installer left the terminal in raw mode"
        for secret in (b"test-user-pass", b"test-disk-key", b"wrong-luks-key"):
            assert secret not in output, "A password was printed in the terminal"
        assert b"26.05" not in output

        logs = list(pathlib.Path(directory).glob("nixith-install.*/install.log"))
        assert len(logs) == 1
        assert logs[0].parent.stat().st_mode & 0o777 == 0o700
        plan = logs[0].read_text()
        assert "::done" in plan and "::fail" not in plan
        if musl:
            assert "musl + BusyBox" in plan and "Limine UEFI" in plan
            assert "mkfs.ext4" in plan and "/dev/example" in plan
            assert all(x not in plan for x in ("cryptsetup", "configuration.nix", "test-user-pass"))
            return
        release = "27.05" if unstable else "26.11"
        pin = "nixpkgs-unstable.json" if unstable else "nixpkgs.json"
        assert f'system.stateVersion = "{release}";' in plan
        assert any("a copy of " in line and line.endswith("/" + pin) for line in plan.splitlines())
        if bios:
            assert 'boot.loader.grub.device = "/dev/example";' in plan
            assert "boot.loader.systemd-boot" not in plan
            assert "1 MiB BIOS boot partition for GRUB" in plan and "mkfs.fat" not in plan
        else:
            assert 'boot.loader.systemd-boot.enable = true;' in plan
        for name in ("developer", "cybersecurity"):
            assert (f"./profiles/{name}" in plan) == (profile == name)
        if profile == "cybersecurity":
            ids = "access system" if subset else (
                "access archives backup data detection files integrity logs packages recovery system"
            )
            groups = " ".join(f'"{name}"' for name in ids.split())
            assert f"nixithos.profiles.cybersecurity.groups = [ {groups} ];" in plan
        else:
            assert "nixithos.profiles.cybersecurity" not in plan
        if subset:
            assert 'nixithos.desktop.displayManager = "sddm";' in plan
        assert ("nixithos.desktop.plasma.enable = true;" in plan) == unstable
        assert (f"boot.kernelPackages = pkgs.{newest};" in plan) == unstable
        assert "mkfs.btrfs" in plan and "/dev/example" in plan
        assert ("cryptsetup luksFormat --type luks2" in plan) == (layout == "erase" and not bios)
        if layout == "split":
            for line in ("size=8192MiB, type=linux, name=home", "size=10240MiB, type=linux, name=nix",
                         "size=512MiB, type=swap", "mkfs.btrfs -f /dev/example3",
                         "mount -t ext4 /dev/example4 /mnt/nix", "mkswap /dev/example5",
                         'swapDevices = [ { device = "/dev/disk/by-uuid/'):
                assert line in plan, line
            assert "snapshots.enable" not in plan
        if layout == "existing":
            assert "sfdisk" not in plan and "mkfs.fat" not in plan
            assert "mkfs.btrfs -f /dev/example2" in plan
            assert "mount /dev/example3 /mnt/home" in plan
            assert all("/dev/example2" in line for line in plan.splitlines()
                       if "wipefs" in line or "mkfs." in line)
        assert "hashedPassword" not in plan
        for secret in ("test-user-pass", "test-disk-key", "wrong-luks-key"):
            assert secret not in plan
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(slave)
        os.close(master)


if __name__ == "__main__":
    for unstable in (False, True):
        with tempfile.TemporaryDirectory() as directory:
            install_plan(sys.argv[1], directory, unstable, profile="developer" if unstable else None)
        with tempfile.TemporaryDirectory() as directory:
            install_plan(sys.argv[1], directory, unstable, profile="cybersecurity", subset=unstable)
    with tempfile.TemporaryDirectory() as directory:
        install_plan(sys.argv[1], directory, musl=True)
    for layout in ("split", "existing"):
        with tempfile.TemporaryDirectory() as directory:
            install_plan(sys.argv[1], directory, layout=layout)
    with tempfile.TemporaryDirectory() as directory:
        install_plan(sys.argv[1], directory, layout="split", height=21, width=60)
    with tempfile.TemporaryDirectory() as directory:
        install_plan(sys.argv[1], directory, bios=True)
    print("PASS: desktop previews, SDDM, UEFI disk layouts, musl + BusyBox, release pins and BIOS/UEFI loaders")
