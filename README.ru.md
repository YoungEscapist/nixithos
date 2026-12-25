<p align="center"><img width="196" src="branding/nixithos.png" alt=""></p>
<h1 align="center">NixithOS</h1>
<p align="center"><strong>Одна конфигурация. Шесть систем инициализации. Выбирай сам.</strong></p>
<p align="center">
  <a href="https://github.com/YoungEscapist/nixithos/releases/latest"><b>Скачать ISO ↗</b></a> ·
  <a href="https://github.com/YoungEscapist/nixithos/releases/download/26.11-20261220/nixithos-tour.mp4">Демо от 20 декабря</a> ·
  <a href="https://nixithos.org/ru/">Сайт</a> ·
  <a href="docs/ru/manual.md">Руководство</a> ·
  <a href="https://github.com/YoungEscapist/nixithos-configs/blob/main/README.ru.md">Конфигурации сообщества</a> ·
  <a href="https://github.com/YoungEscapist/nixithos/discussions">Обсуждения</a> ·
  <a href="README.md">English</a>
</p>
<p align="center"><a href="https://github.com/YoungEscapist/nixithos/actions/workflows/boot.yml"><img alt="Boot tests" src="https://github.com/YoungEscapist/nixithos/actions/workflows/boot.yml/badge.svg?branch=main"></a></p>

NixithOS запускает модули NixOS без systemd в качестве PID 1. В установщике можно выбрать систему инициализации, рабочий стол и профиль пакетов независимо друг от друга. Дистрибутив экспериментальный, для первого знакомства подойдёт виртуальная машина.

<p align="center"><img src="site/img/live.webp" width="49%" alt="Рабочий стол IWC и Caelestia"> <img width="49%" src="site/img/ru/tui-init.webp" alt="Выбор системы инициализации"></p>

## Попробовать без установки

**[Выпуск 26.11-20261225](https://github.com/YoungEscapist/nixithos/releases/tag/26.11-20261225)**. Оба ISO показывают снежинку при загрузке. В установщике можно настроить размеры разделов и выбрать SDDM. В полной системе можно выбрать [экспериментальный ninit](docs/ru/manual.md#службы-и-init) или оставить s6. Live использует Linux 6.18.70 LTS. При выборе отдельной ветки Linux 7.4 возможна долгая сборка из исходников.

Скачай [консольный ISO и SHA256SUMS](https://github.com/YoungEscapist/nixithos/releases/latest) в отдельный каталог. Команда для Linux с KVM запускает образ без дисков компьютера и без сети.

```sh
sha256sum --ignore-missing -c SHA256SUMS &&
qemu-system-x86_64 -enable-kvm -cpu host -smp 2 -m 5G -vga virtio \
  -nic none -boot d -cdrom nixithos-26.11-x86_64-linux.iso
```

* [**Консольный ISO · 1,55 ГиБ**](https://github.com/YoungEscapist/nixithos/releases/download/26.11-20261225/nixithos-26.11-x86_64-linux.iso) открывает установщик. F1 вызывает справку, F10 возвращает в консоль. Для просмотра плана запусти `nixith-installer --dry`.
* [**Графический ISO · 2,16 ГиБ**](https://download.nixithos.org/nixithos/26.11-20261225/nixithos-graphical-26.11-x86_64-linux.iso) запускает IWC и Caelestia. Скачай готовый образ, проверь его по тому же файлу SHA256SUMS и подставь его имя после `-cdrom`. Enter открывает установщик, пробел и Enter оставляют рабочий стол. Super+Enter открывает терминал.
* **26.11 stable** выбран по умолчанию. **27.05 unstable** требует сети. На обоих каналах для дополнительных пакетов может понадобиться интернет. rEFInd доступен только на 26.11 с UEFI.

Нажми **F3** на шаге выбора рабочего стола, входа, оболочки, загрузчика или init, чтобы рассмотреть снимок или логотип. **Esc** возвращает к списку.
«Весь диск» и «Разделить диск» стирают данные после подтверждения.
На UEFI можно назначить существующие разделы GPT и сохранить `/home`. [Разметка, LUKS2 и btrfs](docs/ru/installer-disk.md) · [Профили и свои модули](docs/profiles.md)

В обоих ISO при установке glibc + GNU доступен [профиль «кибербезопасность»](docs/profiles.md#кибербезопасность).
Выбери нужные группы для установленной системы. Для загрузки недостающих пакетов понадобится сеть.
Для live-образа со всеми 75 инструментами выполни `nix-build -A cybersecurity-iso`.

Чтобы проверить свою конфигурацию во временной ВМ, запусти [`nixith preview`](docs/ru/manual.md#проверка-конфигурации-в-вм) без sudo. Из каталога исходников можно выполнить `"$(nix-build -A nixith --no-out-link)/bin/nixith" preview`.

## Как это работает

```nix
{
  nixithos.init = "dinit";
  services.openssh.enable = true;
}
```

При сборке `unitc` переводит описания служб NixOS в формат выбранного менеджера. На установленной системе проверь PID 1 через `cat /proc/1/comm`. После изменения настроек SSH можно применить только их командой `sudo nixith switch --only services.openssh`.

| `nixithos.init` | Управление службами | Проверка загрузки |
| --- | --- | --- |
| `s6` | s6-rc, по умолчанию | `tests.boot` |
| `dinit` | dinit | `dinit.boot` |
| `runit` | runsvdir и runsv | `runit.boot` |
| `openrc` | OpenRC | `openrc.boot` |
| `finit` | [Finit](docs/finit.md), экспериментально | `finit.boot` |
| [`ninit`](https://github.com/YoungEscapist/ninit) | [PID 1 на Rust с проверками Rattle](docs/ninit.md), экспериментально | `ninit.boot` |

[Проверки на двух каналах](docs/compatibility.md) · [Замеры в QEMU](docs/benchmarks.md) · [Ограничения совместимости](docs/ru/status.md)

## Выбор окружения

Соберите установщик командой `nix-build -A installer`. Для просмотра без записи на диск
запустите `result/bin/nixith-installer --dry --firmware=uefi`. На x86-64 с UEFI
по умолчанию выбран **glibc + GNU** для настольных систем и серверов.
**musl + BusyBox** устанавливает минимальную консоль с dinit, ash, Limine и ext4
без шифрования. Авторазметка стирает выбранный диск. [Ограничения](docs/ru/manual.md#выбор-окружения).
Выбор доступен в обоих ISO начиная с выпуска 26.11-20261221.

Инструкции по обновлению ниже относятся к glibc + GNU.

## Обновление установленной системы

Если в `nixith help` нет команды `update`, начни с [инструкции для старых установок](docs/ru/manual.md#первый-запуск-на-старой-системе). Это относится и к ISO от 20 декабря 2026 года.

```sh
nixith update --check
sudo nixith update
```

Первая команда проверяет теги выпусков на GitHub. Если есть обновление, вторая собирает новое поколение из твоей конфигурации и выбирает его для следующей загрузки. Перезагрузись, когда будет удобно.

С `--system` сохраняется текущая ревизия Nixpkgs. С `--packages` обновляется только штатная ревизия Nixpkgs. Команда `sudo nixith update --rollback` выбирает предыдущее поколение для следующей загрузки. [Все режимы и ограничения](docs/ru/manual.md#обновление-установленной-nixithos)

## Проверки на Rattle

На x86-64 Linux команда `nix-build -A verified` собирает [проверки на Rattle](pkgs/nixith-verified/README.md) для планов переключения, порядка запуска служб, лимитов перезапуска, пробной загрузки и очистки снимков. Опция `nixithos.verifiedRestart = true;` подключает правила Rattle к перезапуску служб. В обоих live-образах уже есть `nixith-verified` и включена таблица Rattle. После установки по умолчанию действуют встроенные правила. Исключение — экспериментальный ninit.

## Сборка и участие

```sh
nix-build -A iso             # result/iso/
nix-build -A graphical       # IWC + Caelestia
nix-build -A unstable.dinit.boot
```

[Технический справочник](docs/reference.ru.md) · [Архитектура](docs/ru/design.md) · [Как помочь и что проверяется](CONTRIBUTING.md) · [Сообщить об ошибке](https://github.com/YoungEscapist/nixithos/issues/new/choose)
