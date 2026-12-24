# Compatibility and test coverage

The [26.11-20261225 release checks](https://github.com/YoungEscapist/nixithos/actions/runs/51683796522) tested commit [871ff1e](https://github.com/YoungEscapist/nixithos/commit/871ff1e4e36be1c3aefd7c729f1f3974c309c7be) on x86_64 Linux with QEMU and KVM. [Current jobs](https://github.com/YoungEscapist/nixithos/actions/workflows/boot.yml) may cover newer code.

| Check | [26.11 stable](https://github.com/YoungEscapist/nixithos/actions/runs/51683796522/job/159765343505) | [27.05 unstable](https://github.com/YoungEscapist/nixithos/actions/runs/51683796522/job/159765343867) | Local attribute on stable |
| --- | --- | --- | --- |
| Installer, profiles, SDDM, BIOS and UEFI disk plans | Pass | Pass | `tests.installer-ui` |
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
| [Console and graphical ISOs](https://github.com/YoungEscapist/nixithos/releases/tag/26.11-20261225) | Both booted to the installer under BIOS and UEFI in QEMU with virtio graphics. On the IWC + Caelestia desktop, the welcome terminal, dashboard and installer opened. |
| Screenshots and logos | `tests.installer-previews` checked console rendering, F3 and the Fastfetch logo in the F2 shell. The live desktop showed the same assets in foot. The niri preview was taken in a nested session inside IWC. |
| Partition editor | `tests.installer-disk` created a new GPT and tested reuse on disposable drives. Markers survived on EFI, home and a skipped partition. The installer rejected stale or mounted partitions. [Disk layout guide](installer-disk.md) |
| Swap | `tests.installer-swap` checked two zram devices. A separate installed VM used both disk swap and zram. |
| Boot loaders | On 26.11, `tests.bootloader` installed, reinstalled and rebooted GRUB under BIOS and UEFI, plus Limine, systemd-boot and rEFInd under UEFI. All four UEFI options also reached SDDM in the desktop VM. |
| Updates | Using a local release feed, `nixith update --check` from 26.11-20261222 found the new revision. The same check on 26.11-20261225 kept the bundled tree. Both stable and unstable pins were tested. |
| LUKS2 | Automatic encryption on UEFI with ext4 or btrfs. Partitioning can erase the target disk. |
| Profiles | Optional Nix modules. Packages missing from the image need a cache or a local build. |
| Hardware | This run covers virtual machines. GPU acceleration, suspend, Wi-Fi hardware and installation on physical disks require additional testing. |

At 800×600 some long Fastfetch fields wrap. The Wayland greeter can show `zz` in the keyboard indicator. The English layout worked for login in the test VM.

The [26.11-20261222 release](https://github.com/YoungEscapist/nixithos/releases/tag/26.11-20261222) also covered full installs of glibc + GNU with ninit and musl + BusyBox with dinit. Those results refer to the earlier ISOs.

Use [the hardware thread](https://github.com/YoungEscapist/nixithos/discussions/3) for results. The [detailed support list](status.md) distinguishes historical checks and unsupported unit features.

## Что именно проверено

В выпуске 26.11-20261225 все шесть систем инициализации загрузились на обоих каналах. В GitHub Actions установщик прошёл проверку в псевдотерминале с имитацией диска.

* Оба ISO дошли до установщика в QEMU с BIOS и UEFI. Проверили полноэкранный просмотр по F3 и Fastfetch в консоли по F2. Для снимка niri запустили вложенный сеанс внутри IWC.
* На временных дисках создали GPT и назначили существующие разделы. После разметки сохранились контрольные файлы в EFI, на отдельном разделе `/home` и на пропущенном разделе. Проверили отказ при изменении разметки или занятом разделе. [Руководство по разметке](ru/installer-disk.md)
* Проверили переустановку и повторную загрузку через GRUB с BIOS и UEFI, а также через Limine, systemd-boot и rEFInd с UEFI. Все четыре варианта UEFI дошли до SDDM. Вошли в IWC и проверили подкачку на диске и в zram.
* На локальной копии репозитория `nixith update --check` из выпуска 26.11-20261222 обнаружил новую версию. Повторная проверка из 26.11-20261225 показала, что обновление не требуется.

При разрешении 800×600 длинные строки Fastfetch могут переноситься. В сеансе Wayland индикатор раскладки SDDM может показывать `zz`. В тестовой ВМ пароль вводился в английской раскладке.

Для канала 27.05 нужна сеть. Проверки в виртуальной машине не охватывают физическое оборудование. [Результаты на реальных устройствах](https://github.com/YoungEscapist/nixithos/discussions/3).
