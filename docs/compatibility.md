# Compatibility and test coverage

The [December 22 boot run](https://github.com/YoungEscapist/nixithos/actions/runs/51077203737) tested commit [6cab2fa](https://github.com/YoungEscapist/nixithos/commit/6cab2fa8faf0c820831f548c5e9800aa78e1e6ac) on x86_64 Linux with QEMU and KVM. [Current jobs](https://github.com/YoungEscapist/nixithos/actions/workflows/boot.yml) may cover newer code.

| Check | [26.11 stable](https://github.com/YoungEscapist/nixithos/actions/runs/51077203737/job/157712650590) | [27.05 unstable](https://github.com/YoungEscapist/nixithos/actions/runs/51077203737/job/157712650978) | Local attribute on stable |
| --- | --- | --- | --- |
| Installer, encrypted dry run | Pass | Pass | `tests.installer-ui` |
| s6 | Pass | Pass | `tests.boot` |
| dinit | Pass | Pass | `dinit.boot` |
| runit | Pass | Pass | `runit.boot` |
| OpenRC | Pass | Pass | `openrc.boot` |
| Finit (experimental) | Pass | Pass | `finit.boot` |
| [ninit](ninit.md) (experimental) | Pass | Pass | `ninit.boot` |

Run `nix-build -A tests.boot` or prepend `unstable.` to the attribute for the other channel. The [shared scenario](../tests/boot.nix) checks the selected init, target readiness, failed units, D-Bus, the Nix daemon and shutdown. The installer check drives a terminal with simulated disks. See [measurements](benchmarks.md) for a separate, smaller VM workload.

## Live media and installation

| Feature | Scope |
| --- | --- |
| Console and IWC + Caelestia | [Both 26.11 live images](https://github.com/YoungEscapist/nixithos/actions/runs/50372456110) reached the installer in BIOS-mode KVM with virtio graphics. Both offer either channel for the target system. |
| rEFInd | 26.11 on UEFI only. GRUB is the BIOS option. |
| LUKS2 | Automatic encryption on UEFI with ext4 or btrfs. Partitioning can erase the target disk. |
| Profiles | Optional Nix modules. Packages missing from the image need a cache or a local build. |
| Hardware | This run covers virtual machines. GPU acceleration, suspend, Wi-Fi hardware and installation on physical disks require additional testing. |

Use [the hardware thread](https://github.com/YoungEscapist/nixithos/discussions/3) for results. The [detailed support list](status.md) distinguishes historical checks and unsupported unit features.

## Что именно проверено

В таблице приведены результаты загрузки пяти минимальных систем на двух каналах. Установщик отдельно проверялся в псевдотерминале с имитацией диска. Обе live-системы собраны на 26.11 и загружены в QEMU до экрана установщика. Для установки 27.05 нужна сеть. Об установке и работе на реальном оборудовании можно рассказать [здесь](https://github.com/YoungEscapist/nixithos/discussions/3).
