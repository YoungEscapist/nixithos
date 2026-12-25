# NixithOS manual

NixithOS 26.11 (Zokor) uses the NixOS package set and module language.
Its installer, configuration paths, service manager and rebuild commands
differ from those in the upstream NixOS Manual.

## Start the live image

The graphical image opens IWC + Caelestia. Press Enter in the welcome terminal to install or type a space and press Enter to explore. Super+Enter opens a terminal.

The console image logs in as `nixith` and opens the installer on tty1. Close it
with F10 to get a console, and start it again with `sudo nixith-installer`.
`nixith-net` opens the network screen, and `nmtui` opens NetworkManager's
own interface. F1 opens this manual and F2 starts a shell. Type `exit` to
return from the shell. **F3** enlarges the screenshot in the desktop,
login, shell and loader menus or the logo in the init system menu.
Press **F3**, **Esc** or **Enter** to close the preview. In either live
image, run `fastfetch` in a terminal to see the NixithOS mark.

After selecting a desktop, choose **SDDM** for a graphical
Wayland session picker, ly or greetd with tuigreet for a text greeter,
or console login.

### Userspace

On x86-64 UEFI, choose **glibc + GNU** for the full installer described below.
**musl + BusyBox** goes straight to account creation and disk selection.
It installs an offline dinit and ash console with Limine, UTC, US keyboard
and DHCP on eth0. It always erases the selected disk after confirmation and
uses plain ext4. There is no desktop, LUKS, manual layout or self-hosted
`nixith update`. Use either ISO from release 26.11-20261221 or later.

### Full installation

Choose the stable release to use the packages the image was built from.
Packages absent from the image still need to come from a binary cache or
be built. The `nixos-unstable` option uses a different, pinned package set
and needs network access.

The desktop and kernel menus show package versions for the selected release.
The summary repeats both versions. Linux LTS is the default. The separate
Linux 7.4 option follows the 7.4 series and may require a long local build.
Choose the channel kernel to follow new series with package updates.

The image includes DWR Rattle and IWC, which adds Lua configuration and
an infinite canvas to DWR Rattle. Super+Enter opens foot and Super+Space
opens fuzzel in both sessions. In IWC, Super+D switches between tiling and
the canvas. With console login, DWR Rattle starts on tty1. Start IWC with
`nixithos-iwc-session`.

Choose an optional profile before disk setup. Developer adds Git, ripgrep, jq, Make, GCC and Python. Gaming adds MangoHud, Gamescope and SuperTuxKart. Packages may require a download.

Choose **cybersecurity** for local diagnostics and incident response. All 11 groups
start selected. Use the arrow keys to see their commands, Space to toggle a
group and A to select or clear all. Confirm at least one group with Enter.
Esc discards pending changes and returns to the profile picker. Review the
selected groups before confirming the disk.

Run `nixith-security` to list installed commands, `nixith-security logs` for one
installed group, or `nixith-security --check` to check the commands on PATH.
On the cybersecurity live ISO, F2 opens a shell with the full set of 75 tools.
The profile starts no services. Supply ClamAV signatures separately.

### Disk layout

In the full installer, select a disk and a layout. Check the paths, sizes,
file systems and format actions in Summary. The editor keeps the plan in
memory until the final confirmation.

- **Use entire disk** erases all partitions. On UEFI you can put the
  system in LUKS2 and keep the EFI partition readable. Btrfs creates
  subvolumes for root, home, the Nix store, logs and snapshots.
- **Partition sizes** replaces the disk with a new GPT and erases its data.
  Press Enter on a row, enter a size, then use Left and Right to select
  ext4 or Btrfs. For example, leave `*` on `/`, enter `16` for `/home` and
  `2` for swap. Root receives the rest. You can also split off `/nix`.
  Ctrl+U clears a size. An empty optional row removes that partition.
  These partitions are unencrypted.
- **Use existing partitions** requires GPT and UEFI. Assign a FAT EFI
  partition to `/boot` and a partition to format as `/`. Choose **keep
  contents** to reuse an ext4 or Btrfs `/home` without formatting it.
  Check every row. The boot loader will update files on the EFI partition.
- For other layouts, go back to the disk list and choose manual mounts.
  BIOS installations use GRUB.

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

Run `nixtui` to open system diagnostics and generation comparisons. Doctor
shows the active init, nixpkgs revision, failed services and boot assessment.
Press `2` for generations, `3` for service status and logs or `4` for Nix
Delta. Press `c` in Nix Delta to choose two generation numbers. The
comparison shows package and service changes, closure sizes and the size of
paths added in the second generation.

In Generations, select an entry and press `t` to test it for this session,
`b` to select it for the next boot, `s` to switch now, or `x` to delete it.
Press `5` for the Nix store, then `p` to preview unreachable paths or `g`
to collect them. `F1` opens this handbook.

Run `sudo nixtui` to authenticate once for the session. A regular `nixtui`
session invokes sudo when a confirmed action needs root.

Press `6` for Configuration. On a file-based system using
`/etc/nixith/configuration.nix`, press `a` and enter a package attribute
such as `ripgrep`, or press `s` or `d` and enter a service name such as
`openssh`. Confirm with `y` to build, save the change in
`/etc/nixith/nixtui-settings.json` and activate the result. Press `o` in
the confirmation to choose a full rebuild or a rebuild of the affected
option, and `m` to choose switch, test or next boot. `x` removes a selected
entry managed by this editor.

For an existing configuration, `f` rebuilds the whole system and `o`
accepts one or more option paths for `--only`. `e` opens the configuration
in a terminal editor, `v` previews a build, `t` tests the configuration
and `b` selects it for the next boot.

`nixith channel` shows the running package set and available pins.
`sudo nixith channel stable` or `sudo nixith channel unstable` writes
`/etc/nixith/nixpkgs.json` for the next build. To move from 26.05 to 26.11
under s6, build with `sudo nixith boot` and reboot so the new s6-rc loads
its own service database. Preserve the existing `system.stateVersion`
when upgrading. It selects compatibility defaults for existing data.

### Preview a configuration

Run `nixith preview` as a regular user on x86_64 Linux to boot your
configuration in QEMU while the host keeps running. The default window
uses 4 GiB of RAM and two virtual CPUs. QEMU uses software emulation
when KVM is unavailable.

```sh
nixith preview
nixith preview --headless --file ./my-system/configuration.nix
nixith preview --flake .#laptop --memory 6144 --cpus 4
nixith preview --only environment.systemPackages
```

Source selection follows `nixith build`. The current generation needs
source metadata for `--only`. Use trusted configurations only. Nix can
download dependencies and copy the configuration directory to its store.
Keep secrets outside that directory.

The VM boots the kernel directly with your chosen init. It has a memory-backed
root, a fresh home and no network, host disks or shared directories.
Test boot loaders, partitioning and LUKS unlock separately.
Preview logs into the configured automatic account or the sole normal account.
Otherwise it creates a temporary `nixith-preview` user in the guest.
Choose a specific normal account with `--user NAME`.

Close the window or press Ctrl+A then X in `--headless` mode to discard
the guest and its temporary store image. Large desktops need several GiB
of temporary space. Use `TMPDIR=/path/to/larger/disk nixith preview`
to select a directory. Build outputs remain in the Nix store. The host
profile, boot menu and `./result` stay unchanged.

The [community collection](https://github.com/YoungEscapist/nixithos-configs)
provides example modules to import into your configuration.

### Updating an installed NixithOS system

With a file configuration, run `nixith update --check`, then
`sudo nixith update`. This selects the latest numeric release tag from
YoungEscapist/nixithos on GitHub, builds your full configuration, shows the
changes and selects the new generation for the next boot. Reboot when ready.
Use `sudo nixith update --switch` for immediate activation. Reboot for an
init change.

- `--system` keeps your Nixpkgs revision.
- `--packages` updates only the Nixpkgs revision from the release. Automatic
  pin changes require a `nixpkgs.json` matching one of the two pins shipped
  with the installed command. Missing and custom pins stay untouched.
- `sudo nixith update --build` leaves a generation at `./result`. Review it
  with `sudo nixith diff --system ./result`. To install a trusted build
  using the same Nixpkgs pin, run `sudo nixith update --built ./result`.
  This leaves the configuration on disk unchanged.
- `sudo nixith update --rollback` selects the preceding generation for the
  next boot. Local edits in `/etc/nixith` remain in place.

The updater trusts the repository over HTTPS and checks the fetched commit
against the selected hash. It does not check release signatures. Use
`--rev` with a full trusted commit hash to select an update-capable revision.
For flakes, update the NixithOS input and use `nixith boot --flake`.

#### First update on an older installation

If `nixith help` does not list `update`, build the command once from source.
This includes installations from the `26.11-20261220` ISO. The commands below
select the first commit with the updater and keep your Nixpkgs revision.

```sh
git clone https://github.com/YoungEscapist/nixithos.git nixithos-update
cd nixithos-update
git switch --detach 8f09d81d71e7c273ac12d561ecd183832a0d5aff
nix-build -A nixith -o result-cli
sudo ./result-cli/bin/nixith update --local --system
```

`--local` uses the sources bundled with the invoking CLI. After rebooting,
use `nixith update` directly. Keep `system.stateVersion` unchanged. On x86-64 you can set
`nixithos.verifiedRestart = true;` and add `pkgs.nixithos.verified` to
your system packages before building.

### Try packages and replay generations

Use the package set selected for the next build to run a package in a
temporary shell or preview a change to its source or dependencies.

```sh
nixith package shell ripgrep -- rg --version
nixith package plan hello --with-source=hello=./hello.tar.gz
nixith package build hello --with-input=hello=jq
nixith time-machine 42 -- package shell ripgrep -- rg --version
nixith time-machine 42 -- dry-build
```

`nixith package --help` lists the cloning, commit, version, and
source-hash options. With a remote archive, provide `--source-hash`.
Use an exact `--with-commit` for repeatable Git builds. Replacing an
input requires a compatible package. A transformation that has no
effect in the selected packages is reported as an error. `package check`
rebuilds a previously built package and compares the output.

`time-machine` can show or export the recorded sources and build a
generation using the saved configuration, NixithOS tree, and partial
layers. Use `--pin FILE` or `--channel NAME [--commit CHANNEL_COMMIT]`
to select the package set directly. Builds performed this way produce
a store output or plan.

### Signed pin feeds

A feed is a Git repository with a linear history of SSH-signed commits
that each contain a root-level `nixpkgs.json`. The JSON uses the same
full Nixpkgs commit and SRI `sha256` hash as the bundled pins. Obtain the
introduction commit and OpenSSH allowed-signers file from the feed
maintainer before registering the feed.

```sh
sudo nixith channel trust team https://example.org/team-pins.git COMMIT allowed-signers
sudo nixith channel update team
nixith channel verify team
nixith channel log team
sudo nixith channel use team
nixith time-machine --channel team -- package shell ripgrep
```

`update` checks the signatures of the new commits and rejects rewinds
and merges. `use` writes the selected pin for the next file-based build.
Pass a full feed commit to `use` or `export` to select an older verified
entry. The built-in release pins are distributed with NixithOS. Signed
feeds are an additional way for a maintainer to distribute pins.

### Inspect the compiler bootstrap

`nixith bootstrap report` reports the bootstrap chain for the selected
Nixpkgs. On x86 with the bundled 26.11 pin it reports the minimum-seed
chain from Stage0. `nixith bootstrap check` builds and verifies the seed
assembler. `nixith bootstrap graph` exports the compiler's derivation
graph. `nixith bootstrap rebuild` builds the compiler with binary
substitution disabled and can take considerably longer.

## Boot animation

The live ISO shows the snowflake by default. On a full NixithOS installation the animation is off by default. To enable it,
add this line inside the configuration block in `/etc/nixith/configuration.nix`.

```nix
nixithos.bootSplash.enable = true;
```

Run `sudo nixith boot` and reboot. A hexagon appears on the first console
(`tty1`), then the snowflake grows outwards. The login prompt takes over as
soon as it is ready, even if the animation is still running.

- Press **Esc** to see the current boot messages. To skip the animation for
  one boot, append `nosplash` to the kernel command line in the boot menu.
- With `boot.initrd.luks.devices`, the animation starts after unlocking and
  mounting the disks so the passphrase prompt stays visible.
- The animation needs a TrueColor framebuffer at `/dev/fb0` with `tty1`
  active. Otherwise boot continues in text mode. The serial console stays
  available.

## Services and init

`nixithos.init` selects s6 (default), dinit, runit, OpenRC,
or one of two experimental options, Finit and ninit. Switch init by selecting the new generation with `sudo nixith boot`
and rebooting. Inspect services with `nixith services` and diagnose an
individual unit with `nixith why UNIT`. NixithOS ships compatibility tools
for common `systemctl` and `journalctl` operations. Its init backends
have different support for unit features and live switching.

Starting with 26.11-20261222, the full glibc and GNU installer offers ninit.
To try it on an installed system, set `nixithos.init = "ninit";` in
/etc/nixith/configuration.nix. Optionally add `nixithos.sharedJournal = true;`
for a shared log. Run `sudo nixith boot`, reboot and check PID 1 and the services.

```sh
cat /proc/1/comm
sudo ninitctl status boot
sudo ninitctl list
systemctl list-units --failed
```

If boot takes longer than expected, inspect an individual service with
`journalctl -u NAME.service`. To roll back, boot the previous generation
from the boot menu and restore your old init settings before rebuilding.

`nixith graph` exports the service dependency graph in DOT. Add
`--from sshd.service` to focus the graph, `--reverse` to follow
dependents, `--generation 42` to inspect a saved system, or `--json`
to consume the graph in another program. In the nixtui service list
`g` shows dependencies and `G` shows dependents.

For the module language, the Nix store, packages, and shared NixOS options,
see the [NixOS Manual](https://nixos.org/manual/nixos/stable/) and
`man configuration.nix` on installed systems. For NixithOS-specific
commands and boot or service behavior, use this handbook and
`nixith help`.
