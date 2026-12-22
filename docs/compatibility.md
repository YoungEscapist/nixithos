# Compatibility and test coverage

The [December 22 release checks](https://github.com/YoungEscapist/nixithos/actions/runs/51115811951) tested commit [5672019](https://github.com/YoungEscapist/nixithos/commit/567201963d25442a4655b27b667f8eee4b81fb48) on x86_64 Linux with QEMU and KVM. [Current jobs](https://github.com/YoungEscapist/nixithos/actions/workflows/boot.yml) may cover newer code.

| Check | [26.11 stable](https://github.com/YoungEscapist/nixithos/actions/runs/51115811951/job/157847973707) | [27.05 unstable](https://github.com/YoungEscapist/nixithos/actions/runs/51115811951/job/157847972421) | Local attribute on stable |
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
| Console and IWC + Caelestia | Both [26.11-20261222 images](https://github.com/YoungEscapist/nixithos/releases/tag/26.11-20261222) reached the installer in BIOS-mode KVM with virtio graphics. The console ISO also booted with UEFI. The graphical session opened the Caelestia dashboard and a terminal. |
| glibc + GNU with ninit | The console ISO installed 26.11 stable with networking, UEFI, ext4 and systemd-boot on a blank virtual disk. After rebooting without the ISO, a user logged in on tty1. PID 1 was `ninit`, the kernel was 6.18.70 and `systemctl --failed` listed no failed units. |
| musl + BusyBox | The console ISO installed the minimal system onto a fresh UEFI virtual disk without networking. It reached the login prompt with the ISO removed. |
| rEFInd | 26.11 on UEFI only. GRUB is the BIOS option. |
| LUKS2 | Automatic encryption on UEFI with ext4 or btrfs. Partitioning can erase the target disk. |
| Profiles | Optional Nix modules. Packages missing from the image need a cache or a local build. |
| Hardware | This run covers virtual machines. GPU acceleration, suspend, Wi-Fi hardware and installation on physical disks require additional testing. |

Use [the hardware thread](https://github.com/YoungEscapist/nixithos/discussions/3) for results. The [detailed support list](status.md) distinguishes historical checks and unsupported unit features.

## Что именно проверено

На коммите релиза 26.11-20261222 все шесть систем инициализации загрузились на обоих каналах. Установщик отдельно проверялся в псевдотерминале с имитацией диска. Обе live-системы загрузились в KVM в режиме BIOS до экрана установщика. В графической сессии открылись панель Caelestia и терминал.

Консольный ISO также проверили в режиме UEFI с двумя чистыми виртуальными дисками. После установки образ отключали.

* **glibc + GNU**. Установили 26.11 stable с сетью, ninit, ext4 и systemd-boot. Удалось войти на tty1. Ядро 6.18.70, PID 1 — `ninit`, список `systemctl --failed` пуст.
* **musl + BusyBox**. Без сети установили минимальную систему с dinit и Limine. После загрузки появилось приглашение входа.

Для установки 27.05 нужна сеть. Проверки в виртуальной машине не охватывают физическое оборудование. [Результаты на реальных устройствах](https://github.com/YoungEscapist/nixithos/discussions/3).
