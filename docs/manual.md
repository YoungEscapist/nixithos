# NixithOS manual

NixithOS 26.11 (Zokor) uses the NixOS package set and module language.
Its installer, configuration paths, service manager and rebuild commands
differ from those in the upstream NixOS Manual.

## Start the live image

The image logs in as `nixith` and opens the installer on tty1. Close it
with F10 to get a console, and start it again with `sudo nixith-installer`.
`nixith-net` opens the network screen, and `nmtui` opens NetworkManager's
own interface. F1 opens this manual and F2 starts a shell. Type `exit` to
return from the shell.

Choose the stable release to use the packages the image was built from.
Packages absent from the image still need to come from a binary cache or
be built. The `nixos-unstable` option uses a different, pinned package set
and needs network access.

The image includes IWC, an infinite-canvas Wayland compositor, and DWR,
a lightweight tiling compositor. Both use foot and fuzzel. With console
login, DWR starts on tty1 and IWC can be started with `nixithos-iwc-session`.

The summary shows the target disk before confirmation. Automatic
partitioning erases the entire selected disk. On UEFI it creates the EFI
system partition at `/boot` and an ext4 or btrfs root. The optional LUKS2
container encrypts the system partition. The EFI partition stays readable
by the firmware. BIOS boots with GRUB and the automatic layout uses an
unencrypted root. The btrfs layout separates root, home, Nix store, logs
and snapshots into subvolumes.

Preview an install and inspect its generated configuration from the end
screen by running `nixith-installer --dry`. Add `--firmware=uefi` or
`--firmware=bios` to preview either layout.

## Manual installation and recovery

For a custom layout, use the installer’s Manual partitioning option or
mount the target root yourself at `/mnt`. For UEFI also mount the EFI
system partition at `/mnt/boot`. Then run:

```sh
sudo nixith generate-config --root /mnt
sudoedit /mnt/etc/nixith/configuration.nix
sudo nixith install --root /mnt
```

Set the host name, user and boot loader in the configuration before
installing. The hardware scan writes `hardware-configuration.nix` beside
it. To recover an installed system from the live image, unlock and mount
its file systems as needed and run `sudo nixith enter --root /mnt`.

## Build and update the system

Edit `/etc/nixith/configuration.nix`. Use `sudo nixith diff` to review
changes and `sudo nixith switch` to apply them. `sudo nixith test` applies
a generation for the running session and `sudo nixith boot` selects it
for the next boot. `nixith generations` lists installed generations.
To recover from a failed boot, choose a previous generation in the boot
menu. `sudo nixith rollback` activates the previous generation.

`nixith doctor` opens nixtui to show the active init, nixpkgs revision,
failed services and boot assessment. Press 2 for generations or 3 for
service status and logs. Use `nixith doctor --plain` for a text report.
Press 4 to compare two saved generations and C to choose their numbers.
Nix Delta shows package and service changes, closure sizes and the size of
paths added by the newer generation. Run `nixith compare FROM TO` for the
same report in the shell.

`nixith channel` shows the running package set and available pins.
`sudo nixith channel stable` or `sudo nixith channel unstable` writes
`/etc/nixith/nixpkgs.json` for the next build. To move from 26.05 to 26.11
under s6, build with `sudo nixith boot` and reboot so the new s6-rc loads
its own service database. Preserve the existing `system.stateVersion`
when upgrading. It selects compatibility defaults for existing data.

## Services and init

`nixithos.init` selects s6 (default), dinit, runit, OpenRC or experimental
Finit. Switch init by selecting the new generation with `sudo nixith boot`
and rebooting. Inspect services with `nixith services` and diagnose an
individual unit with `nixith why UNIT`. NixithOS ships compatibility tools
for common `systemctl` and `journalctl` operations. Its init backends
have different support for unit features and live switching.

For the module language, the Nix store, packages, and shared NixOS options,
see the [NixOS Manual](https://nixos.org/manual/nixos/stable/) and
`man configuration.nix` on installed systems. For NixithOS-specific
commands and boot or service behavior, use this handbook and
`nixith help`.
