# NixithOS

[English](reference.md) · **Русский** · [сайт](https://nixithos.org/ru/)

<p align="center"><img src="../branding/nixithos.png" alt="NixithOS" width="420"></p>

NixOS без systemd: init-система и менеджер служб на выбор — s6, dinit,
runit, OpenRC, Finit или ninit. Устройствами управляет `eudev`, журналами — `s6-log`.
По умолчанию используются `s6-linux-init` и `s6-rc`.

NixithOS использует пакеты ветки `nixos-26.11` и систему модулей NixOS.
Он добавляет терминальную панель `nixtui`, частичную пересборку системы,
подписанные каналы Nixpkgs, графы зависимостей служб и инструменты для
повторной сборки сохранённых поколений. Примеры есть в [руководстве NixithOS](../docs/ru/manual.md).

```nix
{ pkgs, ... }: {
  networking.hostName = "box";
  services.openssh.enable = true;
  users.users.alice.isNormalUser = true;

  # свой сервис описывается так же, как в NixOS
  systemd.services.hello = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.ExecStart = "${pkgs.hello}/bin/hello";
  };
}
```

```console
$ cat /proc/1/comm
s6-svscan
$ s6-rc -a list | head -3
basic.target
dbus
dbus-log
```

## Как это устроено

В NixOS каждый демон, точка монтирования и шаг загрузки описан юнитом
systemd — так написаны две тысячи модулей. Выбрасывать их было бы глупо,
поэтому здесь `systemd.services.*` остаётся **моделью данных**: юниты
генерируются тем же кодом, что и в NixOS, а потом компилятор `unitc`
(работает только при сборке системы) превращает каталог юнитов в базу
сервисов s6-rc.

| юнит | что получается в s6-rc |
|---|---|
| `foo.service`, `Type=oneshot` | oneshot `foo` |
| `foo.service`, остальные типы | longrun `foo` + его логгер `foo-log` |
| `foo.target` | oneshot-пустышка: точка синхронизации |
| `foo.mount`, `foo.swap` | oneshot с `mount` / `swapon` |
| `foo.socket` | oneshot: сокет привязывается заранее и лежит в `s6-fdholder`, сервис забирает его при каждом старте |
| `foo.timer` | longrun с планировщиком (`OnCalendar=` и остальное) |
| `dev-….device` | oneshot, ждущий появления устройства |

Процесс каждого сервиса запускает `unit-runtime`: окружение, `User=`,
каталоги (`RuntimeDirectory=` и т. п.), лимиты, capabilities, учётные
данные, готовность (`Type=notify`, `forking`, `dbus`), `Restart=`,
`ExecStartPre/Post`, `ExecStop`, своя cgroup на сервис.

### Две базы вместо одной

У s6-rc один вид зависимости: «запустить после, требовать, перезапускать
вместе». У systemd порядок (`After=`) и требование (`Requires=`) — разные
вещи. Если превратить весь порядок в зависимости, то добавление любого
таймера при `nixith switch` перезапускало бы пол-системы, потому что
всё стоит «после `basic.target`», а тот — «после `timers.target`».

Поэтому из одних и тех же сервисов собираются две базы:

- **`compiled-boot`** — весь порядок записан зависимостями. На ней система
  загружается: s6-rc поднимает всё в правильном порядке и настолько
  параллельно, насколько порядок позволяет.
- **`compiled`** — зависимости только настоящие (`Requires=`, `BindsTo=`).
  На неё система переходит сразу после загрузки (`s6-rc-update`, без единого
  перезапуска) и на ней живёт.

Порядок между юнитами, которые потом запускаются или останавливаются вместе
(`systemctl start`, переключение конфигурации, выключение), восстанавливается
«рангом» — числом, которое растёт вдоль каждого `After=`.

Подробнее — в [docs/ru/design.md](../docs/ru/design.md).

### dinit вместо s6

Init-система — это настройка: `nixithos.init = "dinit";` (установщик тоже
спрашивает). Тогда PID 1 и менеджер сервисов — dinit, а менеджер каждого
пользователя — `dinit --user`; юниты, `systemctl` (и с `--user`), `journalctl`
и журналы остаются теми же. Компилятор
юнитов пишет описания сервисов dinit из того же графа, а так как dinit сам
отличает требование от порядка (`depends-on`, `waits-for`, `after`), одного
набора хватает и для загрузки, и для всего, что после неё: второй базы нет.
Процессы юнита работают под `unit-supervise`, который делает для них то же,
что `s6-supervise` под s6. Переключение на другую init-систему применяет
остальную конфигурацию сразу, а саму init-систему — со следующей загрузки.
Установленная система меняет init так же: строка в
`/etc/nixith/configuration.nix`, `sudo nixith boot` и перезагрузка (тест
`init-change` проводит одну установку через dinit, runit, OpenRC и Finit и обратно
на s6).

```console
$ cat /proc/1/comm
dinit
$ dinitctl list | head -3
[[+]     ] boot
[{+}     ] default
[{+}     ] dbus (pid: 612)
```

### runit, третий

`nixithos.init = "runit";` — PID 1 становится runit, а над каждым процессом
системы стоит `runsv` под `runsvdir`. runit не знает, что нужно сервису, —
знает `unit-rc` (`rcctl list`, `rcctl start …`, команды как у `dinitctl`): он
читает те же описания сервисов, что и dinit, запускает сервис вместе с тем,
что тот требует и чего ждёт, исполняет oneshot-ы, а процессы отдаёт `runsv`
под `unit-supervise`, как у dinit. Остановка — третья стадия runit после того,
как `systemctl poweroff` по порядку остановил юниты. Менеджеры пользователей
остаются деревьями s6. Тесты идут и на нём: `nix-build -A runit.boot` и так
далее.

```console
$ cat /proc/1/comm
runit
$ rcctl list | head -3
[{+}     ] boot
[[+]     ] default
[[+]     ] dbus
```

### OpenRC, четвёртый

`nixithos.init = "openrc";` — PID 1 становится OpenRC (`openrc-init`), а службы
ему отдаются скриптами для `openrc-run`, которые пишет `unitc --init openrc`:
то, что в описаниях dinit зовётся depends-on, waits-for и after, здесь `need`,
`want` и `after` в `depend()`, а что за чем стартует, OpenRC считает сам
(параллельно; в уровне default перечислены загрузочные службы, чтобы их
порядок учитывался, а `boot` ждёт весь набор).
Процессы службы идут под `unit-supervise`, их запускает `start-stop-daemon`, а
готовности ждёт `unit-svwait`; oneshot-ы — просто команды. `openrcctl list`,
`openrcctl start …` — команды `dinitctl` поверх `rc-service`, ими пользуются
systemctl и `switch-to-configuration`; переключение переставляет ссылку
`/run/units/.db` и просит OpenRC перечитать зависимости (`rc-update -u`).
Остановка — дело OpenRC: `systemctl poweroff` говорит `openrc-init`, и тот
останавливает службы в обратном порядке. Менеджеры пользователей остаются
деревьями s6. Тесты идут и на нём: `nix-build -A openrc.boot` и так далее.

```console
$ cat /proc/1/comm
openrc-init
$ openrcctl list | head -3
[{+}     ] boot
[{+}     ] default
[{+}     ] dbus
```

### ninit

Экспериментальный [ninit](https://github.com/YoungEscapist/ninit) запускает
системные службы по графу, построенному при сборке. Пользовательские службы
остаются под управлением s6. [Переход и откат](ru/manual.md#службы-и-init)
требуют перезагрузки. См. [проверки и ограничения](ninit.md).

### Finit

`nixithos.init = "finit";` делает Finit 4.17 PID 1 и менеджером служб.
`unitc --init finit` записывает юниты строфами Finit: `service` для каждого
процесса (под `unit-supervise`, как с dinit) и `task` для каждого oneshot,
target, mount и socket. Finit запускает строфу, когда выполнены её условия;
каждый юнит выставляет своё условие, когда отработал, поэтому то, что systemd
называет `Requires=`, `Wants=` и `After=`, сохраняет смысл, включая
провалившуюся обязательную зависимость, а упавший юнит не задерживает
загрузку. `finitctl list`, `finitctl start …` — команды `dinitctl` поверх
`initctl` Finit, которыми пользуются `systemctl` и `switch-to-configuration`;
переключение переставляет ссылку `/run/units/.db` и заставляет Finit
перечитать конфигурацию. Менеджеры пользователей остаются деревьями s6.
Тесты юнитов на нём: `nix-build -A finit.boot` и так далее; подробности — в
[docs/finit.md](../docs/finit.md).

```console
$ cat /proc/1/comm
init
$ finitctl list | grep -E ' (dbus|nscd|multi-user.target)$'
[{+}     ] dbus
[{+}     ] multi-user.target
[{+}     ] nscd
```

### ninit

Для проверки в виртуальной машине задайте `nixithos.init = "ninit";`.
Менеджер системных служб написан на Rust. Граф рассчитывается при сборке,
правила запуска проверяются на Rattle. Пользовательские службы запускает s6.
В [руководстве по ninit](ninit.md) описаны общий журнал, тесты и замеры.

## Что вместо чего

| было | стало |
|---|---|
| systemd (PID 1) | s6-linux-init → s6-svscan |
| юниты, `systemctl` | s6-rc; `systemctl` остался как тонкая обёртка |
| journald, `journalctl` | s6-log в `/var/log/s6/<сервис>/`, syslog через s6-socklog; `journalctl -u …` читает эти каталоги |
| systemd-udevd | eudev; `.link`-файлы (MTU, MAC, имя) применяет `unit-link` |
| systemd-hostnamed | `hostnamectl` и маленький `hostname-agent` для пользователей вроде dhcpcd |
| systemd-tmpfiles, sysusers | sd-tools (те же правила `tmpfiles.d`) |
| systemd в initrd | скриптовый initrd NixOS с eudev |
| dbus-broker | dbus-daemon |
| systemd-logind | elogind (`services.elogind.enable`; включается сам, если включён X-сервер, менеджер входа или Wayland-композитор) |
| systemd-timesyncd | свой SNTP-клиент (`unit-sntp`), те же опции `services.timesyncd.*` |
| `PrivateTmp=`, `ProtectSystem=` и подобное | mount-пространство имён, `unit-sandbox` |
| `systemd --user` | один s6-svscan на пользователя, поднимается с первой сессией (PAM) |
| socket activation | сокеты в s6-fdholder (переживают перезапуск сервиса) |
| `switch-to-configuration` | свой, на `s6-rc-update` |
| загрузчики | GRUB, Limine — как были; systemd-boot — `bootctl` и EFI-файлы из пакета systemd, больше ничего оттуда |

## Что делать с systemd в пакетах

systemd не запускается, но пакеты nixpkgs собраны с поддержкой его библиотек
(`libsystemd`, `libudev`). Что с этим делать, решает `s6.systemdPackages`:

| значение | что происходит | цена |
|---|---|---|
| `"replace"` (по умолчанию) | пакеты из кэша как есть, под ними подменены `libsystemd` → `libelogind`, `libudev` → eudev | ничего не компилируется; бинарники содержат неиспользуемый код systemd |
| `"rebuild"` | пакеты собираются без поддержки systemd, `udev` → eudev | кэша для таких вариантов нет: часы компиляции для рабочего стола. Единственный режим, меняющий сами пакеты |
| `"keep"` | ничего | библиотеки systemd остаются в замыкании |

Кроме `keep`, система, в замыкании которой остался systemd, не соберётся.
Исключений нет, кроме загрузчика: если включён `boot.loader.systemd-boot`,
`bootctl` и EFI-файлы берутся из пакета systemd (копией с подправленными
путями, без остального пакета) — это загрузчик, а не init.

## Что с пакетами

Меняется init и всё, что к нему привязано; пакеты остаются теми же. В
режиме `replace` это буквально те же бинарники из кэша.

**Работает как раньше:** всё, что просто запускается демоном или командой, —
то есть почти весь nixpkgs: серверы, базы, браузеры, рабочие столы,
игры, Nix сам. Модули NixOS для них — те же две тысячи, без правок.

**Работает через замену:** то, что обращалось к systemd через его
библиотеки. `sd_notify`, `sd_listen_fds`, `sd_login_*`, D-Bus-службы logind
(polkit, рабочие столы, `libseat`) обслуживает elogind. Из публичного API
`libsystemd` двадцать функций elogind не имеет (в основном `sd_device_monitor_*`,
`sd_bus_creds_*pidfd*`) и ещё около двухсот — varlink и JSON; на них
программа получит `-ENOSYS` (или `NULL`), а запускаться будет.

**Не работает, потому что это и есть systemd:** `systemd-networkd`,
`resolved`, `machined`, `homed`, `oomd`, `repart`, `sysupdate`,
`journald` как структурированный журнал, `systemd-cryptsetup` и `initrd` на
systemd. Опции этих модулей на месте (чужие модули их читают), реализации
нет; чем что заменено — таблица выше и [docs/ru/status.md](../docs/ru/status.md).
`networking.useNetworkd` принудительно выключается: интерфейсы, адреса и
маршруты из `networking.*` настраивает скриптовая сеть, а ручной
`systemd.network.*` применять некому (будет предупреждение).
Программы, которые *проверяют* состояние systemd (`systemctl is-system-running`,
`busctl`, журнал по полям), получают ответ тонкой обёртки или ошибку.

## nixith: пересборка системы

Систему собирает и переключает `nixith` — вместо `nixos-rebuild` и прочих
`nixos-*` (их в `PATH` больше нет, `nixith` зовёт их сам, где нужно).
Конфигурация лежит в `/etc/nixith` (система, поставленная раньше, переносит
туда `/etc/nixos` при активации и оставляет на старом месте ссылку).

```console
$ sudo nixith switch              # собрать, сделать загрузочной, переключиться
$ sudo nixith boot | test         # только загрузочной / только переключиться
$ nixith build | dry-build        # собрать (./result) / показать, что соберётся
$ nixith build-vm                 # то же в QEMU
$ sudo nixith rollback            # назад на прошлое поколение
$ nixith generations              # поколения системы
$ sudo nixith switch --flake /etc/nixith#box   # flake: nixithConfigurations.box
```

Если выбрать в меню загрузчика старое поколение, на этот раз загрузятся его
системные пакеты и службы. Правки в `/etc/nixith` и файлы в `/home` сохранятся.
[Снимок Btrfs](ru/installer-disk.md) восстанавливают отдельно.
Команда `readlink -f /run/booted-system` покажет, что загрузилось,
а `readlink -f /run/current-system` — какая система активна сейчас.

**Пересобрать часть конфигурации, не трогая остальное:**

```console
$ sudo nixith switch --only services.nginx
$ sudo nixith switch --only environment.systemPackages,users.users
$ nixith parts                    # из чего собрана работающая система
```

`--only` берёт путь опции или группы опций. Опции под этими путями получают
те значения, которые им даёт конфигурация *сейчас*; всё остальное — те, что у
работающей системы, даже если в файлах оно уже поменялось. Так можно
поправить и применить одну службу, оставив недоделанные правки в другом месте
файла на потом. Остальное вычисляется в те же пути в store, поэтому
`switch-to-configuration` его не трогает (проверено: после
`--only services.openssh.ports` у новой системы другой только
`etc/ssh/sshd_config`, а `sw`, ядро и initrd — те же пути).

Как это устроено ([lib/nixith.nix](../lib/nixith.nix)): каждая система, собранная
`nixith`, хранит в `nixith/source.json` копию каталога конфигурации (или
flake), из которого собрана, с деревом и nixpkgs, которыми вычислялась, — это
часть её замыкания. Частичная сборка вычисляет эту основу как была и
добавляет «слой»: определения опций под `--only` из текущей конфигурации, выше
всех определений основы. Новые частичные сборки ложатся слоями поверх
(`nixith parts` их показывает), полная `nixith switch` начинает с новой
основы. Значит, в каталоге конфигурации не стоит держать секреты: он
копируется в store, как и всё, на что конфигурация ссылается путём.

**Увидеть, что сделает переключение, и почему юнит такой:**

```console
$ nixith diff                     # собрать и показать, что изменит переключение
$ nixith diff --rollback          # …что изменит возврат на поколение назад
$ nixith why nginx                # почему юнит работает (или нет), чем кончил
$ sudo nixith services            # список юнитов в консоли
```

`nixith diff` собирает систему, как `switch`, и до переключения раскладывает
юниты по тому, что с каждым будет: остановлен (исчез из конфигурации),
остановлен и запущен снова (`stopIfChanged`), перезапущен, перезагружен
(`reloadIfChanged`), запущен или изменён, но оставлен работать
(`restartIfChanged = false`) — и с причиной, прочитанной из определений
юнитов: `ExecStart changed (nginx-1.26 -> nginx-1.28)`,
`restartTriggers changed (nginx.conf)`, `new unit`. Затем пакеты, которые
меняются (`nix store diff-closures`; `--full` — все строки). Ничего не
меняет; от root ещё видит, какие юниты работают сейчас (`sudo nixith diff`).
`--system ПУТЬ` сравнивает уже собранную систему. Классификация та же, что у
`switch-to-configuration`: `switch-to-configuration plan`.

При стандартных настройках установка обычной консольной утилиты оставляет
polkit и AccountsService запущенными. Изменения в `share/polkit-1` или
`share/accountsservice` системного профиля по-прежнему вызывают перезапуск
соответствующей службы. При ошибке запуска проверьте `sudo nixith why polkit.service`
и `sudo nixith why accounts-daemon.service`. После устранения причины повторите
`sudo nixith switch`.

Службы, запущенные до входа пользователя с помощью `loginctl enable-linger`,
могут запрашивать выключение через polkit с учётом текущего сеанса.
При обновлении с предыдущей версии перезагрузитесь в новое поколение,
чтобы обновились elogind и менеджер пользователя. Проверить настройку
автозапуска можно командой `loginctl show-user "$USER" -p Linger`.
Обновление сохраняет уже включённый автозапуск.

`nixith why ЮНИТ` говорит всё, что знает менеджер служб: состояние и чем
кончил (код выхода или сигнал), что о нём говорит s6 или dinit, цепочку
`Wants=`/`Requires=` от целевого юнита по умолчанию, которая его тянет (или
что не тянет никто, и что запускает вместо этого: сокет, таймер), кто ещё его
тянет, какие зависимости упали, и конец журнала. Зависимости берутся из
`deps.tsv` базы служб.

`nixith services` — список юнитов (ncurses) с состояниями: `/` — фильтр, `f` —
все, работающие, упавшие или остановленные, Enter — статус и конец журнала
(`w` — то же, что `nixith why`), `s`, `x`, `r` — запустить, остановить,
перезапустить через `systemctl` (нужен root). `nixith services --list
[ФИЛЬТР]` печатает то же строками.

**Команды `nixith rollback --service ЮНИТ` нет**, и не от недосмотра. Юнит —
это больше, чем его определение. Под s6 определение скомпилировано в одну
двоичную базу, чьи run-скрипты называют свои данные путём этой базы; под dinit
одна ссылка указывает на базу, которую читают все службы. Одна служба из
прошлого поколения потребовала бы базы, склеенной из двух, перекомпилированной,
с согласованными зависимостями обеих, а следующему `switch` пришлось бы знать,
что этот юнит не то, что говорит работающая база. И старое определение
работало бы с новыми `/etc`, пользователями и файлами, которые положил
активационный скрипт и с которыми служба никогда не проверялась. Надёжное
есть: `nixith diff` — посмотреть до переключения, `nixith rollback` — вся
система целиком, `nixith switch --only services.ИМЯ` — после того как
в конфигурации возвращён старый текст этой части.

Остальные инструменты — подкоманды или `nixith-*`: `nixith install`
(`nixith-install`), `nixith generate-config` (пишет в `/etc/nixith`),
`nixith enter`, `nixith option`, `nixith version`, `nixith edit`.

### Выпуск: стабильный или нестабильный

Система собирается из одного nixpkgs. Из какого — говорит файл рядом с
конфигурацией, `/etc/nixith/nixpkgs.json` (ветка, ревизия и её хеш); без
файла это тот nixpkgs, из которого собрана работающая система. В дереве
закреплены стабильный выпуск (`lib/nixpkgs.json`, сейчас
`nixos-26.11`) и ревизия `nixos-unstable` (`lib/nixpkgs-unstable.json`,
ветка разработки 27.05). Установщик спрашивает, какой взять, а потом его меняет
`nixith channel`:

```console
$ nixith channel
the nixpkgs of the running system: 26.11 (1fbe61b5b277)
  stable:   nixos-26.11 26.11 (1fbe61b5b277)
  unstable: nixos-unstable 27.05 (23bf3288d87f)
$ sudo nixith channel unstable     # пишет /etc/nixith/nixpkgs.json
$ sudo nixith boot && reboot       # в новый выпуск лучше загрузиться
```

На s6 в новый выпуск можно только загрузиться: в 26.11 s6-rc 0.7, а он не
читает живую базу служб s6-rc 0.6, под которым работает система 26.05,
поэтому `nixith switch` на другой выпуск отказывается и говорит об этом.

В nixpkgs 26.11 убрали скриптовый initrd, а первая стадия здесь именно такая.
Половины модулей, которые её снабжали (LUKS, LVM, файловые системы,
программный RAID, шрифт и раскладка консоли), сохранены в
[modules/system/boot/scripted](../modules/system/boot/scripted) такими, какими
были в 26.05. Скриптовый initrd в NixithOS 26.11 не поддерживает корень на
ZFS или bcachefs, clevis, корень на iSCSI и multipath, Plymouth, сеть, SSH и
OpenVPN в initrd. Сам образ собирается только из стабильного выпуска.
`nix-build -A unstable.tests.boot` (и остальное под `unstable.`) запускает
тесты на нестабильной ревизии.

## Flakes

Работают в обоих видах, и `nixpkgs` остаётся вашим:

```nix
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  inputs.nixithos.url = "github:YoungEscapist/nixithos";
  inputs.nixithos.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, nixithos, ... }: {
    # штатный nixosSystem плюс один модуль
    nixosConfigurations.box = nixpkgs.lib.nixosSystem {
      modules = [ nixithos.nixosModules.default ./configuration.nix ];
    };

    # или то же через готовую обёртку; `nixith --flake .#box2` ищет сначала
    # nixithConfigurations, потом nixosConfigurations
    nixithConfigurations.box2 = nixithos.lib.system {
      modules = [ ./configuration.nix ];
    };
  };
}
```

`nixosModules.default` отключает через `disabledModules` те модули nixpkgs,
которые и есть интеграция с systemd, возвращает их опции (без реализации) и
добавляет модули этого дерева. Оверлей с пакетами дерева (`pkgs.nixithos`)
модуль подключает сам через `nixpkgs.overlays`; если вы задаёте
`nixpkgs.pkgs` готовым набором, добавьте в него `nixithos.overlays.default`.

Ревизия nixpkgs должна быть та, под которую написан список модулей
(`modules/parts.nix` проверяет это при вычислении и говорит, что именно
сдвинулось).

## Имя и знак

Система называет себя NixithOS: `NAME=NixithOS`, `ID=nixithos` в
`/etc/os-release`, а значит, и в меню загрузчика, в приветствии консоли и у
всех, кто читает этот файл. Машина без имени зовётся `nixith`, конфигурация
лежит в `/etc/nixith`, система в store — `nixith-system-…`, живой
пользователь ISO — `nixith`, команды — `nixith …`. Осталось только
`ID_LIKE=nixos`: это не имя, а сведения для программ («ведёт себя как NixOS»),
по ним они узнают раскладку системы. Знак —
[branding/nixithos-symbolic.svg](../branding/nixithos-symbolic.svg), он же символами в
[branding/logo.txt](../branding/logo.txt):

```
                        .
                        :
             _____      |      _____
                  \     |     /
                   \    |    /
                    \   |   /
        ______       \     /       ______
              \        \ /        /
                \    ___|___    /
                /   /       \   \
              /    /         \    \
. --- -------<    <           >    >------- --- .
              \    \         /    /
                \   \_______/   /
                /       |       \
        ______/        / \        \______
                     /     \
                    /   |   \
                   /    |    \
             _____/     |     \_____
                        |
                        :
                        '
```

`fastfetch` показывает его сам: в системе есть
`/etc/xdg/fastfetch/config.jsonc` с этим логотипом (свой
`~/.config/fastfetch/config.jsonc` пользователя главнее). Сам fastfetch
ставится опцией `nixithos.branding.fastfetch.install = true;` (сборка без
необязательных зависимостей) или как угодно иначе. `nixithos.branding.enable =
false;` возвращает имя NixOS.

Для fastfetch используется символьная снежинка шириной 49 столбцов и высотой 23 строки.

Знак есть и картинками (`nixithos.branding.artwork`): значок `nixithos` в
`share/icons/hicolor` и `share/pixmaps` (на него ссылается `LOGO=nixithos` в
os-release) и фоны меню загрузки ISO.

На экране выбора загрузчика нажмите **F3**, чтобы развернуть снимок меню.
Для GRUB есть отдельные снимки в режимах BIOS и UEFI. GRUB, Limine и rEFInd
используют тему со снежинкой. В systemd-boot остаётся текстовое меню
с названием NixithOS и автоматическим выбором режима консоли.
Параметр `nixithos.theme.enable = false;` отключает оформление загрузчиков
и менеджеров входа. Свои настройки темы имеют приоритет.

На live-образе снежинка включена по умолчанию. Чтобы включить на установленной системе [анимацию снежинки при загрузке](ru/manual.md#снежинка-при-загрузке),
задайте `nixithos.bootSplash.enable = true;`. Заставка работает в скриптовом
initrd без Plymouth.

## ISO: живая система и установка

```console
$ nix-build -A iso                  # result/iso/nixithos-26.11-x86_64-linux.iso
```

Основной образ ([images/iso.nix](../images/iso.nix)), тот, что в релизах, —
штатный минимальный установочный образ NixOS на этом дереве со своим
установщиком в консоли: грузится по BIOS (syslinux) и UEFI (GRUB), в меню —
знак NixithOS, дальше на tty1 сам входит живой пользователь `nixith` (без
пароля) и сам запускается **nixith-installer**
([pkgs/nixith-installer](../pkgs/nixith-installer)).

Установщик на Rust работает на русском и английском языках. Он
настраивает Wi-Fi (в том числе скрытые сети, WPA2, WPA3, WEP и 802.1X),
Ethernet и PPPoE, показывает превью рабочего стола и экрана входа и ведёт
журнал установки. Профили сети можно перенести в установленную систему.
Для отдельной настройки сети запустите `nixith-net`. Выпуск по умолчанию —
26.11 Zokor (stable). Для установки 27.05 Axolotl (unstable) нужна сеть.
Подключиться можно прямо при выборе канала. Загрузчик rEFInd доступен только в 26.11.

Перед подтверждением установщик показывает диск и схему разметки.
После подтверждения [install.sh](../pkgs/nixith-installer/install.sh)
размечает диск или использует разделы, смонтированные в `/mnt`, создаёт
конфигурацию и устанавливает систему. Пароли учётных записей сохраняются
как хеши yescrypt. Для просмотра плана запустите `nixith-installer --dry`.
[Руководство NixithOS](../docs/ru/manual.md) доступно без сети по команде
`nixith manual` или по F1 в установщике.

На UEFI доступны LUKS2 для ext4 и btrfs, отдельные подтома btrfs и снимки
перед переключением конфигурации: [шифрование и снимки](../docs/ru/installer-disk.md).
Оба образа используют один TUI. Графический образ запускает IWC + Caelestia и предлагает открыть установщик в терминале. См. [профили](profiles.md).

Вручную, без установщика:

```console
# nixith generate-config --root /mnt
# nixith install
```

`nixith install` ставит NixithOS тем же путём, что `nixith switch`
([lib/nixith.nix](../lib/nixith.nix)), так что установленная система с первого
поколения умеет `nixith switch --only …`. Проверено в QEMU: разметка GPT,
systemd-boot, загрузка установленной системы.

Шаги установщика: язык и часовой пояс, раскладка, пользователь, затем то,
что будет стоять в системе:

| шаг | выбор | в конфигурации |
|---|---|---|
| Desktop | IWC, IWC + Caelestia, DWR Rattle, GNOME, KDE Plasma, Hyprland, niri или без стола | `nixithos.desktop.<имя>.enable` |
| Login | ly, greetd (tuigreet), SDDM или консоль | `nixithos.desktop.displayManager` |
| Shell | Bash, Zsh, fish, Nushell | `users.users.<имя>.shell` |
| Bootloader | systemd-boot, Limine, GRUB, rEFInd | `boot.loader.*` |

дальше несвободное ПО и разметка. На BIOS загрузчик всегда GRUB: остальные
три здесь только для UEFI. Без менеджера входа автовход идёт через консоль.
DWR Rattle стартует при входе на tty1, IWC можно запустить командой
`nixithos-iwc-session`. Конфигурацию установщик пишет в `/etc/nixith` и
ставит через `nixith install`. Пакеты IWC и DWR Rattle входят в образ.
Для остальных столов при установке нужна сеть.

Для графического входа выберите SDDM или укажите
`nixithos.desktop.displayManager = "sddm";`. При установке Plasma
установщик покажет вариант SDDM с темой Breeze.

[Снимки меню](../branding/screenshots) сделаны в QEMU. Рабочие столы,
оболочки и экраны входа сняты в разрешении 1600×1000. Для niri использован
вложенный полноэкранный сеанс Wayland. На активной виртуальной консоли
Linux установщик выводит изображения через `/dev/fb0`, в foot использует
SIXEL. В остальных терминалах доступен упрощённый цветной просмотр.
**F3** разворачивает снимок, **F3**, **Esc** или **Enter** возвращают
к списку. Подробности разметки есть в [руководстве](ru/installer-disk.md).

Столы целиком проверены в QEMU (`nix-build -A configs.desktops.vm`, вход
`yarik`/`yarik`): ly на tty1; GNOME, Plasma (Wayland) и Hyprland
входят и рисуют рабочий стол; niri стартует целиком, но на программном
рендере QEMU рисовать отказывается («software EGL renderers are skipped») —
нужна видеокарта. Блокировка экрана GNOME 50 требует GDM, с ly она выключена
(GNOME сам пишет об этом при входе).

## Собрать и посмотреть

Нужен Nix. Всё остальное он скачает или соберёт сам.

```console
$ nix-build -A configs.vm.vm        # система в QEMU
$ ./result/bin/run-six-vm           # вход: root / root

$ nix-build -A tests.s6-rescan      # перезапуск наблюдателей s6 во временном каталоге
$ nix-build -A tests.boot           # следующие тесты запускают ВМ
$ nix-build -A tests.units          #   поведение юнитов по одному свойству
$ nix-build -A tests.switch         #   переключение конфигурации на лету
$ nix-build -A dinit.desktop-switch # службы рабочего стола и выключение из сеанса
$ nix-build -A tests.login          #   вход с консоли и по ssh
$ nix-build -A tests.replace        #   режим replace: кэш + подменённые библиотеки
$ nix-build -A tests.elogind        #   сессии и loginctl
$ nix-build -A tests.user-services  #   пользовательские сервисы, systemctl --user
$ nix-build -A tests.bootloader     #   GRUB (BIOS и UEFI), Limine, systemd-boot, rEFInd

$ nix-build -A upstream.openssh     # штатный тест из nixpkgs против этого дерева
$ nix-build -A upstream.networking.scripted.static   # имена — как у nixosTests
```

Свою конфигурацию:

```nix
# system.nix
(import /path/to/nixithos { }).eval { modules = [ ./configuration.nix ]; }
```

```console
$ nix-build system.nix -A config.system.build.toplevel
```

или через flake — см. выше.

## На живой системе

```console
$ systemctl status sshd             # привычные команды работают
$ systemctl restart nginx
$ journalctl -u nginx -f

$ s6-rc -a list                     # а это родные
$ s6-svstat /run/service/sshd
$ tail -F /var/log/s6/sshd/current
$ cat /run/uncaught-logs/current    # лог загрузки и всего, у чего нет своего логгера
```

`systemctl stop X` останавливает один сервис, как в systemd.
`s6-rc -d change X` — сервис и всё, что его требует.

## Дополнительная совместимость юнитов

- Сетевые правила `IPAddressAllow=` и `IPAddressDeny=` и правила устройств
  `DevicePolicy=` и `DeviceAllow=` действуют на cgroup системной службы.
- `PrivateUsers=` создаёт пространство имён пользователей. Для системных
  служб доступны `self`, `identity`, `full` и управляемые диапазоны UID/GID
  для root-служб при включении соответствующей опции.
- `.automount` и `x-systemd.automount` монтируют файловые системы при первом
  обращении. Таймер простоя задаётся через `TimeoutIdleSec=` или
  `x-systemd.idle-timeout=`.
- `systemctl start foo@new` и `systemctl start foo@new.socket` создают
  экземпляры из установленных шаблонов служб и сокетов.
- Декларативные `containers.*` используют nspawn с
  `s6.systemdPackages = "keep"`. На хосте остаётся выбранный init NixithOS.

## Чего пока нет

Оставшиеся ограничения, включая `PrivatePIDs=`, `SocketBind*=` и
автоматическое отображение UID/GID на монтированиях в режиме `managed`,
перечислены в [статусе совместимости](../docs/ru/status.md).

## Лицензия

MIT, как у nixpkgs. Файлы `modules/system/boot/stage-1*` и `stage-2-init.sh`
взяты из nixpkgs и изменены.
