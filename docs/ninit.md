# ninit

Experimental system manager for NixithOS on x86-64 Linux. Try it in a VM and keep a bootable generation with your previous init. Changing PID 1 takes effect on the next boot. The default remains s6.

```nix
{
  nixithos.init = "ninit";
  # Optional. This changes logging behaviour.
  nixithos.sharedJournal = true;
}
```

Remove the second setting for separate s6-log processes. To revert, select the previous generation in the boot menu, remove both settings and rebuild. A live switch between two ninit generations reloads the service graph. It keeps the running PID 1 binary until reboot.

The [standalone repository](https://github.com/YoungEscapist/ninit) includes a Makefile and a diskless QEMU test. For offline builds, [pkgs/ninit](../pkgs/ninit) mirrors the [ninit directory at `1896ccf`](https://github.com/YoungEscapist/ninit/tree/1896ccf70cd44fc4a3459ae479f23f59c0e2117c/ninit). See [boot and service query measurements](runtime-benchmarks.md) for dinit and ninit.

## How it works

* [unitc](../pkgs/unitc/unitc.py) emits an ordered plan with argument vectors and required, wanted and ordering-only edges. A build step checks dependency ranks and all eight scheduling inputs against the [Rattle rules](../pkgs/nixith-verified/src/policy.rt). It also generates tables for switch decisions. The proofs cover those rules. The scheduler, system calls and behaviour of individual services still need runtime tests.
* When instantiating service or socket templates, `systemctl` runs `/run/current-system/s6-db/bin/unitc`. With this layout, updating the compiler alone keeps the `systemctl` store path in service environments unchanged. The first switch from the older layout can still change that path.
* [PID 1](../pkgs/ninit/main.rs) reads the plan, starts independent jobs concurrently, waits for readiness through epoll and reaps children. A small [C adapter](../pkgs/ninit/linux.c) handles Linux interfaces. Shutdown orders dependent stops before their prerequisites. The existing fd holder and unit runtime provide socket activation, hooks and service restart handling. User services use s6. There is no kexec command.
* Use `sudo ninitctl list` and `sudo ninitctl status multi-user.target` for the manager view. Use `systemctl` and `journalctl` for unit names and logs. Status queries for active services and planning generation changes have Rust implementations. The shell still handles general unit commands, activation and the independent audit path.
* With ninit, `nixithos.verifiedRestart` and `s6.logging.nativeLauncher` default to true. Other init systems can opt into the Rust launcher separately. It uses the original launcher for console forwarding. Custom logging scripts and user units retain their existing handling.
* The optional shared journal replaces individual loggers for eligible system services. It writes UTC timestamps and rotates each service at about 1 MB, retaining ten archives. It requires the default logging script and omits console forwarding. New producers fall back to individual loggers if the socket is unavailable. Existing streams will need a service restart if the collector dies.

## Tests and measurements

Run these in the repository on a KVM host. Set `--arg nixpkgs /path/to/nixpkgs` on each build to select a local checkout. Use distinct trial names to rerun measurements.

```sh
nix-build --no-out-link -A verified -A tests.installer-ui
nix-build --no-out-link -A tests.replacement-checks -A tests.unit-links
nix-build --no-out-link -A ninit.boot -A ninit.units -A ninit.switch -A ninit.journal
nix-build --no-out-link -A ninit.user-services -A ninit.replace -A ninit.sandbox -A ninit.login
nix-build --no-out-link -A ninit.unit-policies
nix-build --no-out-link -A tests.boot
python3 tests/logger.py
for init in dinit ninit; do
  nix-build --no-out-link benchmarks --argstr init "$init" --argstr trial local1
done
nix-build --no-out-link benchmarks --argstr init ninit --arg sharedJournal true --argstr trial shared1
```

Look for `NIXITH_RESULT` in the build log. The last three fields are guest uptime at the first successful readiness probe in seconds, memory in KiB and process count. See [measurement methodology](benchmarks.md) and [local samples](../benchmarks/ninit-local.json). These are separate from the published two-channel tests. No desktop session, physical installation or live ISO was tested in this experiment.

## Combined results on Nixpkgs 26.11

These [local measurements](../benchmarks/ninit-26.11-local.json) compare two ninit snapshots on Nixpkgs 26.11 at `1fbe61b5b277`. The second snapshot includes the Rust reference filter, the service runtime changes and the status query optimizations. Each median covers six pairs in alternating order on a Ryzen 7 5800X. The tests and builds ran one at a time in a separate Nix store.

| Measure | Before | After |
| --- | ---: | ---: |
| Full SSH port rebuild, s | 20.27 | 9.79 |
| Only `services.openssh.ports`, s | 20.66 | 10.22 |
| Guest uptime at readiness probe, s | 11.60 | 11.97 |
| Used memory after 10 s, MiB | 250.2 | 248.5 |
| Tasks after 10 s, including kernel threads | 164 | 159 |

The rebuilds used a warm base, a Nixpkgs path argument and disabled substitution. They include evaluation and building, with activation excluded. Every optimized rebuild reused the user service database.

The minimal KVM guest used two vCPUs, 1536 MiB, the default DHCP wait and separate loggers. It had fewer tasks in all six pairs. The readiness probe succeeded earlier in three pairs and later in three. The results show no consistent boot speedup. The probe also depends on the speed of each version's `systemctl`.

The measurements precede the change to how the system locates the template compiler. The following experiments use local Nixpkgs 27.05pre-git unless stated otherwise. Compare timings within each series.

## Rebuilding after an SSH port change

The user service database now has its own store path. A system service change can reuse it through `s6-db/user`. The two entries for `ninit-database` in a rebuild log cover compiling system services and rewriting their library references. Only the first invokes `unitc`.

The replacement checks read the plain reference graph. Nix can scan imported symbols while it rewrites dependencies. The final closure is still checked for forbidden references. A missing symbol or a forbidden dependency stops the build before activation.

On a Ryzen 7 5800X with Nix 2.35.6 and local Nixpkgs 27.05pre-git, the median full rebuild fell from 20.58 to 8.15 seconds. The median for `--only services.openssh.ports` fell from 22.01 to 8.29 seconds. Both versions already used ninit. These are six paired trials per mode with Nixpkgs passed as a path. See the [samples and source hashes](../benchmarks/ninit-performance.json). The benchmarks include evaluation and building. A partial rebuild still evaluates the base configuration and the selected options.

With Nixpkgs passed as a string the full rebuild took 13.49 seconds before and 8.35 seconds after the change. This control already avoids copying the Nixpkgs tree when importing the library. It includes four complete pairs. The interrupted pair was excluded.

Use a clean source tree and a new port range for each run. This example uses the project's default Nixpkgs pin. Pass `--nixpkgs /nix/store/...-source` to select a local source instead.

```sh
NIX_CONFIG='max-jobs = 2
cores = 2' python3 benchmarks/measure.py --init ninit --rebuild-only --base-port 5100 --trials 6
```

Use `--nixpkgs-arg string` to exercise the string argument separately. Validation runs after timing. It checks the generated SSH port, source layers and reuse of the user database.

### Rewriting larger packages

A later change uses a [streaming Rust filter](../pkgs/rewrite-references.rs) when building ninit systems. It matches store basenames and embedded store hashes in ASCII and UTF-16LE, including matches split across reads. The other backends keep the shell builder to avoid adding Rust to their build requirements. The filter runs at build time only.

The table covers dumping a local package as a Nix archive, replacing references and restoring the result on tmpfs. The sed rules were prepared before timing. Each median covers four paired trials. Re-dumping every restored tree gave a byte-for-byte match to the reference. These are separate from the SSH rebuild timings above.

| Local package | Input, bytes | sed, ms | Rust, ms |
| --- | ---: | ---: | ---: |
| Firefox unwrapped 159.0 | 404,394,000 | 2,085.79 | 273.64 |
| GTK 4.22.5 | 31,854,824 | 152.35 | 50.32 |
| Qt Base 6.12.0 | 90,802,384 | 778.18 | 123.60 |

To compare on a local package, put a JSON array of old and new store path pairs in `pairs.json`. The first pair describes the package itself. Only the original input package must exist. Keep each pair the same length and choose a temporary filesystem with room for two copies of the package. The [raw data](../benchmarks/ninit-performance.json) include examples under `nar_rewrite.samples`. The program checks output equality before reporting times in milliseconds.

```sh
tool=$(nix-build --no-out-link -E 'let pkgs = import (import ./lib/nixpkgs.nix) {}; in pkgs.callPackage ./pkgs/rewrite-references.nix {}')
TMPDIR=/dev/shm python3 benchmarks/references.py "$tool" pairs.json
```

Add `--filter-only` to time reading a pre-dumped archive and discarding the output. This omits packaging and restoration.

## Runtime startup and guest readiness

Bash 5.3 now collects exported names and functions in arrays, saving three subprocesses per system runtime invocation. In a separate startup probe, 40 calls to `unit-runtime` with an unknown command took a median of 304 ms after the change and 365 ms before it. This probe includes launching and parsing the script. It does not start services.

Six paired KVM boots with DHCP and separate loggers showed no overall boot speedup. Median uptime at the first successful `multi-user.target` probe went from 12.68 to 13.04 seconds. The changed version was slower in four pairs and faster in two. The [raw data](../benchmarks/ninit-performance.json) include guest journal timestamps and memory and process counts measured ten seconds after readiness.

### Local readiness and DHCP

The optional network probe compares two settings of `networking.dhcpcd.wait` in the same minimal guest. The default `any` waits for an address. With `background`, services can start before the machine has a usable route. Keep the default for services that depend on the network being ready at startup.

```sh
for mode in any background; do
  nix-build --no-out-link benchmarks --argstr init ninit --argstr trial net1 --argstr dhcpWait "$mode"
done
```

In `NIXITH_DHCP`, the last three fields are uptime at the successful target probe, whether `eth0` already had both a global IPv4 address and a default route (1 or 0), and uptime at the first successful network check at or after the target probe. This does not test external connectivity. The probe also checks that `dhcpcd.service` is active. Its measurements are separate from `NIXITH_RESULT`.

In four pairs, local readiness took a median of 12.84 s with `any` and 6.65 s with `background`. All four default guests had a route at the target probe. None of the four background guests did. The first successful address and route check came at 12.91 s and 12.55 s respectively. The two settings change when services can start, and these measurements do not establish faster network configuration.

### Single-property status queries

When polling an active target, the ninit client asks PID 1 for the current state. For a running service it checks the runtime state and the supervisor. An alias, a transition or an unsupported argument falls back to the full implementation. On all six backends, requests for one common property can skip collecting unrelated fields.

In one minimal guest the median cost of `systemctl --no-pager show multi-user.target --property=ActiveState` fell from 29.89 to 4.92 ms. For `dbus.service` it fell from 36.33 to 4.95 ms. Each figure is the median of six batches of ten calls divided by ten. The PID and quiet activity queries stayed near 5 ms. All 100 comparisons of output and exit status matched before timing. A faster probe can affect the observation time of a boot benchmark.

Use [status.sh](../benchmarks/status.sh) inside a test VM with paths to the two `systemctl` scripts. Keep that basename and point each script at its corresponding `ninitctl`. The output gives the trial, query, version and microseconds for ten calls. See [the samples](../benchmarks/ninit-performance.json) for the exact commands.

### Idle virtual consoles and forking services

An ordinary dormant getty now uses one waiter. When the console becomes active it starts agetty with the same PID. A Type=forking service has one signal relay that monitors the daemon through a pidfd where the kernel supports it. Both changes apply to the shared runtime.

Four paired ninit VM checks found 66 userspace processes after the change and 72 before it in every pair. The foreground waiters for tty2 through tty6 and the forked DHCP daemon, including the waiters' immediate children, went from 12 to 6 processes. Their combined median proportional set size (PSS) fell from 10.88 to 0.72 MiB. This measures the selected processes only. The guest also had 87–91 kernel tasks. The user count includes the test shell.

Run [waiters.py](../benchmarks/waiters.py) with the minimal ninit test driver on a KVM host. It prints a separate `NIXITH_WAITERS` record with memory in KiB.

```sh
driver=$(nix-build --no-out-link benchmarks -A driver --argstr init ninit --argstr trial waiters)
"$driver/bin/nixos-test-driver" --test-script "$PWD/benchmarks/waiters.py"
```

## По-русски

В [отдельном репозитории ninit](https://github.com/YoungEscapist/ninit) есть Makefile и тест загрузки в QEMU без диска. Для автономной сборки в [pkgs/ninit](../pkgs/ninit) включены [исходники версии `1896ccf`](https://github.com/YoungEscapist/ninit/tree/1896ccf70cd44fc4a3459ae479f23f59c0e2117c/ninit). [Замеры загрузки и опроса служб](runtime-benchmarks.md#результаты) охватывают dinit и ninit.

`ninit` — экспериментальный PID 1 для NixithOS на x86-64. Начните с виртуальной машины. В конфигурации выше достаточно первой настройки. Вторая включает общий журнал без вывода на консоль. Оставьте предыдущее поколение в меню загрузки для отката. Смена PID 1 требует перезагрузки.

Граф служб рассчитывается при сборке. Rattle проверяет порядок зависимостей и правила допуска к запуску. Сам планировщик написан на Rust, для части системных вызовов используется C. Службы пользователя по-прежнему запускает s6. Команды `systemctl` и `journalctl` доступны, состояние менеджера можно посмотреть через `sudo ninitctl list`. При сбое общего журнала для восстановления старых потоков может понадобиться перезапуск служб.

Для запуска экземпляров служб и сокетов по шаблону `systemctl` использует `/run/current-system/s6-db/bin/unitc`. Между поколениями с такой структурой обновление одного компилятора сохраняет путь к `systemctl` в окружении служб. При первом переходе со старой структуры путь ещё может измениться.

Для сравнения используйте команды выше с одинаковой версией Nixpkgs. Время в `NIXITH_RESULT` включает задержку опроса тестовой машины. Десятью секундами позже тест измеряет занятую память и число процессов вместе с потоками ядра и вспомогательными программами.

## Локальные результаты 21 декабря 2026 года по UTC

Медианы трёх запусков минимальной системы в QEMU/KVM на Ryzen 7 5800X. Гостю выделены два виртуальных процессора и 1536 МиБ. Использован локальный Nixpkgs 27.05pre-git. [Исходные измерения](../benchmarks/ninit-local.json) содержат хеш дерева Nixpkgs.

| Вариант | До multi-user.target, с | Занято, МиБ | Процессы |
| --- | ---: | ---: | ---: |
| dinit | 13,19 | 248,9 | 158 |
| ninit | 12,67 | 253,0 | 162 |
| ninit с общим журналом | 12,96 | 246,9 | 149 |

На хосте одновременно шли сборки и тесты. Во время серии менялись проверки входных данных и ожидание логгера при остановке. Диапазоны времени загрузки пересекаются. Для сравнения скорости перед выпуском стоит повторить замеры на одной зафиксированной версии и свободном хосте. Сравнивать их с результатами CI для 26.11 напрямую нельзя.

* В тесте запуска 52 логгеров медиана пяти повторов составила 77,2 мс для Bash и 33,2 мс для Rust. Отсчёт заканчивается при получении сигналов готовности. Проверка записи идёт отдельно.
* На базе системных служб dinit компилятор unitc затратил 209 мс против 228 мс в f902059. Проверены 11 пар запусков. При отключённом новом логгере результаты генерации совпали по содержимому и правам файлов для s6, dinit, runit, OpenRC и Finit.
* В одной проверке 4066 файлов исходный поиск зависимостей через readelf занял 1,45 с. Пакетный фильтр с повторной проверкой занял 0,31 с. Оба способа нашли одни и те же 62 файла. Проверка наличия требуемых символов сохранена. Это время поиска кандидатов, одна из частей пересборки.
* После прогрева я трижды менял порт SSH в отдельной минимальной конфигурации с ninit. Медиана полной пересборки составила 20,80 с, частичной с выбором `services.openssh.ports` — 24,85 с. Время включает вычисление конфигурации и сборку без активации. Порядок чередовался. Использовались два задания Nix по два ядра. В журналах полной и частичной сборки повторяются создание базы служб и проверка замены библиотек.

### Совместный замер на Nixpkgs 26.11

На Nixpkgs 26.11 версии `1fbe61b5b277` сравнили две сборки ninit. Вторая включает фильтр ссылок на Rust, изменения запуска служб и ускоренные запросы состояния. Все замеры на Ryzen 7 5800X шли последовательно в отдельном хранилище Nix. В таблице приведены медианы [шести пар для каждого показателя](../benchmarks/ninit-26.11-local.json). Порядок версий в каждой следующей паре менялся.

| Показатель | До | После |
| --- | ---: | ---: |
| Полная пересборка при смене порта SSH, с | 20,27 | 9,79 |
| Только `services.openssh.ports`, с | 20,66 | 10,22 |
| До успешного опроса `multi-user.target`, с | 11,60 | 11,97 |
| Занято через 10 с, МиБ | 250,2 | 248,5 |
| Процессы через 10 с, включая потоки ядра | 164 | 159 |

Для каждой версии заранее собрали базовое поколение. Nixpkgs передавали как путь, загрузку готовых пакетов из кешей при пересборке отключили. Измеряли вычисление конфигурации и сборку без активации. Во всех оптимизированных сборках при смене порта SSH сохранилась база пользовательских служб. Эту серию завершили до переноса ссылки на компилятор шаблонов.

Минимальная ВМ использовала два виртуальных процессора, 1536 МиБ памяти, штатное ожидание DHCP и отдельные журналы служб. Процессов стало меньше во всех шести парах. В трёх парах готовность зафиксировали раньше, в трёх позже. Устойчивого ускорения загрузки не видно. На время опроса влияет и скорость `systemctl` соответствующей версии.

### Повторный замер после оптимизаций

[Результаты по каждому запуску и хеши исходников](../benchmarks/ninit-performance.json) относятся к двум локальным версиям с ninit. Для каждого варианта предварительно собрали базовое поколение. Измеряли время от запуска `nix-build` до получения нового поколения, без активации. Порядок версий чередовали, для каждого запуска выбирали новый порт. Сборки шли по одной, без одновременных тестов в KVM.

| Изменение порта SSH | Пар запусков | Медиана до, с | Медиана после, с | Сокращение времени |
| --- | ---: | ---: | ---: | ---: |
| Полная пересборка, Nixpkgs передан как путь | 6 | 20,58 | 8,15 | 60,4% |
| Только `services.openssh.ports`, Nixpkgs передан как путь | 6 | 22,01 | 8,29 | 62,3% |
| Полная пересборка, Nixpkgs передан строкой | 4 | 13,49 | 8,35 | 38,1% |

В контрольной серии со строкой исходная версия уже избегала повторного копирования Nixpkgs при импорте библиотеки. В расчёт вошли четыре завершённые пары. У прерванной пары сохранилось только одно время.

Изменение системной службы теперь позволяет сохранить базу пользовательских служб. В каждом замере проверены порт в `sshd_config`, метаданные поколения и путь к этой базе. Две записи `ninit-database` в журнале соответствуют компиляции системных служб и последующей замене ссылок. Пользовательский `unitc` при смене порта больше не запускается. Проверки символов и запрещённых зависимостей продолжают останавливать несовместимые сборки.

Для повторения используйте команду с `--rebuild-only` выше из чистой копии исходников. Выберите новый диапазон через `--base-port`, чтобы Nix не вернул готовые результаты. Для контрольной серии добавьте `--nixpkgs-arg string`. Опция `--only` сохраняет остальные настройки базового поколения. Для этого сценария время частичной и полной пересборки осталось близким.

### Замена ссылок в крупных пакетах

После серии с SSH в сборки ninit добавлен [потоковый фильтр на Rust](../pkgs/rewrite-references.rs). Он заменяет имена и хеши путей Nix в ASCII и UTF-16LE. Работает только во время сборки. Остальные init сохранили вариант с `sed`, чтобы для них не потребовалась установка компилятора Rust.

В каждом из четырёх парных замеров на пакет учитывались упаковка в NAR, замена ссылок и восстановление файлов на tmpfs. Медианы для Firefox составили 2085,79 и 273,64 мс, для GTK — 152,35 и 50,32 мс, для Qt Base — 778,18 и 123,60 мс. Все 24 восстановленных дерева при повторной упаковке побайтово совпали с эталоном. Это отдельная проверка обработки пакетов из локального хранилища. Её результаты нельзя переносить на время полной пересборки ОС.

### Время запуска служб и загрузки

В Bash 5.3 подготовка окружения системной службы теперь обходится без трёх дочерних процессов. В отдельной пробе 40 последовательных вызовов `unit-runtime` заняли 304 мс против 365 мс по медиане семи пар. Каждый вызов завершался после разбора скрипта с кодом 100 для неизвестной команды. В пробе не запускались сами службы.

Для проверки влияния на загрузку сравнили две версии ninit в KVM. В гостевой системе изменили только подготовку окружения, сохранили DHCP и отдельные журналы служб. Измерили шесть пар с чередованием порядка запуска.

| Медиана | До | После |
| --- | ---: | ---: |
| До успешного опроса `multi-user.target`, с | 12,68 | 13,04 |
| Занято через 10 с, МиБ | 249,5 | 248,1 |
| Процессов через 10 с | 161,5 | 161 |

**Ускорение загрузки не подтверждено.** В четырёх парах новая версия достигла готовности позже, в двух раньше. Диапазон до изменения составил 11,72–13,11 с, после него 11,84–14,03 с. По гостевому журналу между запуском DHCP и достижением `multi-user.target` прошло около 6,5–6,9 с по медиане. В это время выполнялись и другие службы.

### Ожидание сети

В отдельной серии из четырёх пар сравнили два значения `networking.dhcpcd.wait` в той же минимальной виртуальной машине. Проверка `NIXITH_DHCP` фиксирует время готовности `multi-user.target`, проверяет глобальный IPv4-адрес и маршрут по умолчанию на `eth0` и при необходимости продолжает ждать их появления. Доступ в интернет не проверялся.

| Ожидание DHCP | До готовности локальных служб, с | Адрес и маршрут уже есть | До первой успешной проверки сети, с |
| --- | ---: | ---: | ---: |
| `any` по умолчанию | 12,84 | 4 из 4 | 12,91 |
| `background` | 6,65 | 0 из 4 | 12,55 |

В таблице приведены медианы времени. Проверка сети начинается после опроса цели, поэтому время успешной проверки может быть позже фактического появления маршрута. При фоновом DHCP локальные службы готовы раньше. Ускорение настройки сети не подтверждено. Включайте `networking.dhcpcd.wait = "background";` только если службы при запуске могут обойтись без сети. Значение по умолчанию сохранено.

### Время ответа systemctl

В одной работающей VM сравнили две версии `systemctl`, каждую со своим `ninitctl`. В 100 проверках совпали стандартный вывод, поток ошибок и код возврата. Проверяли в том числе псевдонимы, запросы нескольких свойств и отсутствующие службы. Затем провели шесть пар серий по десять вызовов, чередуя порядок версий. В таблице приведена медиана времени серии в расчёте на один вызов.

| Запрос | До, мс | После, мс |
| --- | ---: | ---: |
| `ActiveState` для `multi-user.target` | 29,89 | 4,92 |
| `ActiveState` для `dbus.service` | 36,33 | 4,95 |
| `show -p MainPID --value dbus.service` | 4,99 | 5,00 |
| `is-active -q dbus.service` | 5,05 | 5,06 |

Для цели клиент проверяет текущее состояние у PID 1. Для работающей службы он читает состояние службы и проверяет процесс наблюдения. При неоднозначном результате управление возвращается общей реализации. На всех шести системах инициализации при запросе одного распространённого свойства можно пропустить сбор остальных полей. Ускорение опроса может изменить момент, когда тест заметит готовность системы.

### Неактивные консоли и службы с Type=forking

Для обычной виртуальной консоли процесс ожидания теперь запускает `agetty` с тем же PID при переключении на эту консоль. Для служб с `Type=forking` один процесс передаёт сигналы демону и следит за его завершением через `pidfd`. На старых ядрах без `pidfd` сохраняется периодическая проверка. Оба изменения относятся к общему коду запуска служб.

В четырёх парах загрузок ninit число пользовательских процессов уменьшилось с 72 до 66 в каждой паре. Для пяти консолей tty2–tty6 и службы DHCP оставалось шесть процессов ожидания вместо двенадцати. Медиана их суммарной пропорциональной доли физической памяти (PSS) снизилась с 10,88 до 0,72 МиБ. В расчёт PSS входят только процессы ожидания и их непосредственные потомки. Сам демон DHCP, наблюдатели `unit-supervise` и остальная система в этот показатель не входят.

[Отдельная проверка](../benchmarks/waiters.py) считает пользовательские процессы вместе с тестовой оболочкой. Дополнительно наблюдалось от 87 до 91 потока ядра. Суммарное число процессов в более ранних замерах загрузки включает и потоки ядра.
