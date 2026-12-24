# Disk layout, LUKS2 and Btrfs

The full glibc installer on both live images has a disk editor. To try it with
a simulated 32 GiB disk, run `nixith-installer --dry --firmware=uefi`. The dry
run also provides three example GPT partitions. The musl installation uses
its own whole-disk ext4 layout.

## Set partition sizes

1. Select the target disk and **Partition sizes**. This option creates a new
   GPT and **erases the entire disk** when installation is confirmed.
2. Select `/`, `/home`, `/nix` or swap and press **Enter**. A number means GiB.
   Examples include `16`, `8G`, `512M` and `1T`. Use **Ctrl+U** to clear a field.
   One row can contain `*` to take the remaining space. If all sizes are fixed,
   unused space stays unallocated.
3. Use **Left** and **Right** on the file system field to choose ext4 or Btrfs.
   Leave optional rows empty to omit them. Choose **Use this layout** and
   check the summary. **Esc** returns to the previous screen.
4. Only the final **Install** action writes to the disk. Back up any files
   you need before confirming.

UEFI reserves 1 GiB for a FAT32 EFI system partition. BIOS reserves 1 MiB for
GRUB. GPT and alignment take another 2 MiB. The minimum size for `/` is
2 GiB. Desktop packages and generations need substantially more space in
`/nix` or on the root partition. A disk swap partition supplements zram.
Custom partitions have no automatic encryption or snapshot subvolumes.

## Reuse existing GPT partitions

On UEFI, choose **Use existing partitions**. Select each partition and
press **Enter** to assign its role. The installer leaves the GPT intact.

| Role | Action |
| --- | --- |
| `/boot` | Keep an existing FAT EFI system partition. Boot loader files will be updated. |
| `/` | Format as ext4 or Btrfs. Required. |
| `/home` | Keep existing ext4 or Btrfs contents, or explicitly format a partition. |
| `/nix` | Format as ext4 or Btrfs. |
| swap | Initialise as swap. |
| Skip | Leave this partition alone. The default on all rows. |

Only use **keep contents** for a separate home file system. For an existing
Btrfs subvolume layout, LVM, RAID, encrypted devices, BIOS reuse or multiple
disks, use the manual mounts entry on the disk list. Mount the target at
`/mnt` and, on UEFI, its EFI system partition at `/mnt/boot`. The editor does
not resize existing partitions or move files. If a target is mounted, in use
or has changed since review, recheck the disk before proceeding.

## Whole disk

The console installer offers LUKS2 encryption when erasing a disk on a UEFI
machine. It asks for a separate passphrase twice and shows LUKS2 in the final
disk summary. The EFI system partition stays unencrypted so the boot loader
can load the kernel and initrd. Unlock the system partition at boot.

The passphrase travels to the backend through an anonymous pipe. It is checked
before unmounting or erasing the disk, and is not placed in the environment,
command arguments, configuration or installation log. Automated callers use
`NI_ENCRYPT=1` and an already-open descriptor `NI_LUKS_FD` (at least 3).
An existing `/dev/mapper/cryptroot` must be closed by its owner before another
encrypted installation; the installer does not close it automatically.

Both ext4 and btrfs can be encrypted. Automatic encrypted BIOS layouts are not
supported. Manual partitioning keeps its existing workflow and hardware scan.
The graphical and console images share this installer.

When automatically formatting btrfs the installer creates:

| Subvolume | Mount point |
| --- | --- |
| `@` | `/` |
| `@home` | `/home` |
| `@nix` | `/nix` |
| `@log` | `/var/log` |
| `@snapshots` | `/.snapshots` |

Each mount uses zstd compression and noatime. The generated configuration enables
`nixithos.snapshots`: before `nixith switch` or `nixith boot`, read-only snapshots
of `/` and `/home` are taken. The default retention is ten sets. Operations are
serialized with a lock; a failed snapshot warns and lets activation continue.

Use `nixith snapshots list`, `create`, `delete ID...` or `prune`. Configure
`nixithos.snapshots.paths`, `.directory` and `.keep` for an existing btrfs system.
The directory must already exist on the destination btrfs filesystem. Snapshot
names derived from configured paths must be distinct.

These are filesystem state snapshots. They exclude `/nix` and `/var/log`, do not
pin Nix store closures and are not an automatic filesystem restore mechanism.
Use Nix generations for software rollback and keep independent data backups.
Restoring the root subvolume requires a separate offline recovery procedure.

Validation:

```sh
nix-build -A tests.installer-disk  # actual ext4/btrfs and LUKS2 layouts in a VM
nix-build -A tests.snapshots      # snapshots, retention, concurrent operations, switch
nix-build -A tests.installer-ui   # encryption form in a PTY; no network/disk access
```

Validation on 2026-11-06: disk layouts passed (71.34 seconds), snapshots including
the switch hook passed (30.69 seconds), and the encryption form PTY test passed.
An actual ISO installation with LUKS2/btrfs/systemd-boot and dinit booted after
passphrase entry. The installed system's snapshot and switch checks passed after
fixing skipped ExecCondition starts (also covered by the dinit units suite).
Full installation evidence is in the separate VM handoff and logs; the automated
disk-layout test intentionally stops before installation.
