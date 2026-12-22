# NixOS and NixithOS in QEMU

[Boot and service queries, 22 December 2026](runtime-benchmarks.md) · [Результаты на русском](runtime-benchmarks.md#результаты)

The [local ninit comparison](ninit.md#combined-results-on-nixpkgs-2611) covers rebuilds, boot and memory on Nixpkgs 26.11 at `1fbe61b5b277`. A [separate rebuild series](ninit.md#rebuilding-after-an-ssh-port-change) uses 27.05pre-git. Both ran on a different host from the CI measurements below. Compare within each series.

Medians from three runs per init on one GitHub-hosted Linux runner (AMD EPYC 9V45, Nix 2.36.1). [CI log](https://github.com/YoungEscapist/nixithos/actions/runs/50373030989) · [Raw samples](../benchmarks/26.11.json) · [Runner](../benchmarks/measure.py) · [Guest](../benchmarks/default.nix)

| System | Uptime at ready (s) | Used (MiB) | Processes | Closure (MiB) | Full (s) | Partial (s) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| systemd | 13.71 | 261.3 | 107 | 906.3 | 4.27 | — |
| s6 | 14.62 | 263.1 | 197 | 1137.7 | 17.62 | 17.67 |
| dinit | 14.22 | 249.8 | 158 | 1137.0 | 17.47 | 18.05 |
| runit | 14.96 | 256.0 | 195 | 1137.1 | 17.23 | 17.22 |
| openrc | 16.16 | 262.3 | 162 | 1137.1 | 16.75 | 16.79 |

In this run dinit used the least memory. The upstream guest reached the readiness probe first and rebuilt the SSH port change faster. Partial builds applied a narrower change and had similar timings to full NixithOS builds.

We attempted all six systems. The Finit benchmark timed out waiting for the guest test shell on its first trial. It has no complete sample in this run. Both regular Finit [boot checks](compatibility.md) passed.

## Finit on a separate host

The [isolated rerun](https://github.com/YoungEscapist/nixithos/actions/runs/50379184756) completed all three trials. GitHub assigned a different processor (AMD EPYC 7763, Nix 2.36.1). Compare within this set only. The first timeout remains unexplained. [Raw Finit samples](../benchmarks/26.11-finit.json)

| System | Uptime at ready (s) | Used (MiB) | Processes | Closure (MiB) | Full (s) | Partial (s) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Finit | 21.84 | 257.5 | 160 | 1137.3 | 23.00 | 23.06 |

## What the numbers cover

* **Boot and idle** use the minimal NixOS profile, the same pinned [26.11 package set](../lib/nixpkgs.json), two vCPUs and 1536 MiB of guest RAM. The first row uses upstream NixOS. The others use NixithOS in the default replacement mode. The driver reads guest uptime when it observes `multi-user.target`. This includes test-driver readiness and polling delay. Firmware and desktop startup are outside this metric.
* After another ten seconds, memory is `MemTotal − MemAvailable` and processes are numeric directories under `/proc`, including kernel tasks and test helpers. These measurements include the VM test framework.
* **Size and rebuilds** use a separate minimal installed-system configuration with SSH enabled. Size is the NAR size of the full closure, including any saved sources needed to replay generations. It is measured once per system. ISO size and compressed download size differ.
* After a warm-up build, each timed build changes the SSH port. A full build evaluates the whole configuration. A partial build selects `services.openssh.ports` relative to the saved base. The order alternates and each input is distinct. Times include evaluation and building, without activation or a reboot. Limiting the scope can require extra evaluation. No equivalent partial command was run for upstream NixOS.
* This is one shared runner, one evaluation order and a small sample. Cache state, host load and test overhead vary. Check the spread in the raw data before drawing conclusions about small differences. The results describe these systems as configured. They do not isolate the cost of PID 1.

## Reproduce

On an x86_64 Linux Nix builder with KVM and `nixos-test`, use a fresh directory. It takes substantial space to realise all six systems. The [manual workflow](../.github/workflows/benchmarks.yml) provides the runner settings.

```sh
git clone https://github.com/YoungEscapist/nixithos
cd nixithos
mkdir ../compare
git archive 277db70 | tar -x -C ../compare
cd ../compare
python3 benchmarks/measure.py | tee ../results.txt
```

To repeat only the Finit workload from a clean checkout of current main, run `python3 benchmarks/measure.py --init finit`.

Each `SAMPLE` line holds one system. The boot triples contain seconds, KiB and process count. The other fields are bytes and seconds. Use a fresh store for the same cache conditions. Re-running identical builds in an existing store may reuse finished derivations.

## Как читать результаты

На другом компьютере для ninit провели [парное сравнение сборок и загрузки на 26.11](ninit.md#совместный-замер-на-nixpkgs-2611) и [отдельные замеры на 27.05pre-git](ninit.md#повторный-замер-после-оптимизаций). Сопоставляйте результаты внутри каждой серии.

В первой строке обычный NixOS, ниже четыре конфигурации NixithOS на том же наборе пакетов. В этом прогоне тест Finit не дождался запуска оболочки, хотя обе обычные проверки загрузки прошли. На отдельной машине с другим процессором Finit прошёл три раза. Его результаты вынесены во вторую таблицу. В таблицах приведены медианы трёх запусков. Время загрузки измерено по часам гостевой системы при обнаружении `multi-user.target`. Память и число процессов измерены ещё через десять секунд. Размер полного набора зависимостей приведён в МиБ для отдельной минимальной системы с SSH. Последние две колонки показывают время полной и частичной пересборки при смене порта SSH без активации. Цифры зависят от загрузки хоста и состояния кеша. Для сравнения конкретных компьютеров и графических окружений нужны отдельные замеры.
