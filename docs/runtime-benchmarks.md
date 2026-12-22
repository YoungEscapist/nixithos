# Boot and service queries, 22 December 2026

[Samples and ranges](../benchmarks/runtime-20261222.json) · [Test configuration](../benchmarks/default.nix) · [Guest probe](../benchmarks/runtime.py) · [Русский](#результаты)

The first three rows compare the local worktree at 08:25 MSK (based on `f902059`, already including ninit) with the integrated update. Both sides use Nixpkgs 26.11 at `1fbe61b5b277`. The last row compares the clean `4211ecb` tree with the performance patch on its own pinned revision `dd3cfcafd316`. That patch also includes earlier work on the runtime. Compare within each row.

## Boot

Each cell shows the medians before and after the change. One pair is two cold guest boots in alternating order. All 68 boots ran one at a time under KVM on a Ryzen 7 5800X with Nix 2.35.6. Each minimal guest had two vCPUs and 1536 MiB RAM. Every run verified PID 1, an IPv4 address and a default route on eth0 at the readiness probe.

| Init | Pairs | Stage 2 (s) | Target (s) | Probe (s) | Target earlier |
| --- | ---: | ---: | ---: | ---: | ---: |
| dinit, DHCP | 8 | 2.34 → 2.314 | 11.512 → 10.956 | 12.515 → 11.03 | 6 |
| ninit, DHCP | 12 | 2.344 → 2.285 | 11.774 → 10.951 | 12.375 → 11.13 | 10 |
| ninit, static IPv4 | 8 | 2.428 → 2.304 | 5.936 → 5.657 | 6.095 → 5.71 | 7 |
| dinit, DHCP (main) | 6 | 2.422 → 2.327 | 12.361 → 11.502 | 13.005 → 12.225 | 6 |

Stage 2 comes from the kernel log. Target is the first `Reached` entry for `multi-user.target` in the unit journal, converted to guest uptime using the guest clock after startup. Probe is uptime when the driver observed readiness. It includes polling delay and the cost of the query itself. The last column counts pairs in which the new guest reached the target earlier. Guest timing excludes firmware and desktop login.

With DHCP, the median interval between Stage 2 and *starting* dhcpcd fell from 2.7045 to 2.342 seconds on local dinit and from 2.641 to 2.297 seconds on ninit. It fell in all 20 local DHCP pairs. The time waiting for a lease varied. The static IPv4 control uses the QEMU network without dhcpcd. The distribution still uses its usual DHCP settings.

## Processes and memory

| Init | Tasks created | Idle tasks created | User processes | Selected PSS (MiB) | Used (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| dinit, DHCP | 1621.5 → 1244.5 | 9.5 → 4 | 63 → 60 | 7.7 → 2.66 | 243.94 → 240.54 |
| ninit, DHCP | 1594 → 1230.5 | 9 → 4 | 66 → 63 | 7.73 → 2.67 | 245.02 → 241.71 |
| ninit, static IPv4 | 1354 → 1018 | 6 → 1 | 58 → 55 | 7.7 → 2.83 | 238.93 → 228.15 |
| dinit, DHCP (main) | 1972 → 1251 | 10 → 4 | 69 → 59.5 | 6.62 → 2.66 | 247.38 → 238.99 |

The first two counters use Linux's cumulative `processes` field in `/proc/stat`, including threads. They count tasks created up to two seconds after the network check and additional tasks created over ten idle seconds, respectively. The idle window includes the probe's own sleep. The user process count excludes kernel threads. Selected PSS sums proportional memory for the user manager, device watcher and Nix daemon socket activator, plus their immediate children. Used is guest-wide `MemTotal − MemAvailable`. Both values include measurement noise.

## Service queries

[Command comparisons](../benchmarks/check-status.sh) cover standard output, standard error and exit status, including missing services and aliases. The [timing script](../benchmarks/status.sh) runs both clients against the same running manager in one VM per init. Cells show median milliseconds per invocation over six alternating pairs. Each sample uses ten invocations for the four short queries and one for each listing.

| Init | Matched | Target | Service | PID | Quiet | Units | Unit files |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| dinit | 153 | 23.406 → 16.038 | 25.113 → 8.386 | 25.047 → 8.601 | 25.86 → 8.397 | 678.217 → 86.827 | 96.459 → 18.252 |
| ninit | 153 | 6.148 → 2.434 | 5.943 → 2.116 | 6.225 → 2.264 | 6.495 → 2.206 | 710.919 → 88.059 | 104.012 → 19.274 |
| s6 | 153 | 21.303 → 13.32 | 22.881 → 10.953 | 23.8 → 10.89 | 23.123 → 10.847 | 693.894 → 145.514 | 98.992 → 16.457 |
| runit | 153 | 21.528 → 14.259 | 23.796 → 8.421 | 23.449 → 8.395 | 23.567 → 8.275 | 690.578 → 92.561 | 94.885 → 16.954 |
| openrc | 153 | 28.424 → 20.99 | 30.78 → 8.566 | 30.035 → 8.399 | 30.354 → 8.231 | 704.029 → 91.428 | 93.382 → 17.745 |
| finit | 153 | 70.229 → 61.137 | 71.954 → 8.343 | 72.065 → 8.177 | 71.733 → 8.102 | 710.86 → 132.125 | 97.781 → 17.336 |

Target and Service read `ActiveState` for `multi-user.target` and `dbus.service`. PID reads the D-Bus main PID. Quiet checks whether D-Bus is active. Units and Unit files request complete listings. The ninit client handles common reads in Rust, falling back to the shell when necessary.

## Upgrading dinit guests

The new switch script starts prerequisites before restarting dependents. Older generations carry their own switch script. In a VM, a live rollback to an unpatched dinit generation stalled on restarting dhcpcd. To return to that generation, boot it from the boot menu. Live rollback requires the ordering fix in the *destination* generation as well. The [cross-generation test](../tests/runtime-upgrade.nix) supports `--arg rebootRollback true` for testing this case.

## Reproduction

Run in a candidate checkout with `BASE` set to an absolute path to the matching old source tree. Use the same candidate probe and Nixpkgs for both guests. Use a unique trial ID for each run to avoid cached test results. For the static control, add `--arg staticIPv4 true` to both ninit boots. For the status comparison, use the local baseline with ninit support.

```sh
nix-build --no-out-link benchmarks --argstr init dinit --arg runtimeDetails true \
  --arg guestSource "$BASE" --argstr trial before01
nix-build --no-out-link benchmarks --argstr init dinit --arg runtimeDetails true \
  --arg guestSource "$PWD" --argstr trial after01
nix-build --no-out-link benchmarks/status.nix --arg baseline "$BASE" \
  --argstr init dinit --argstr trial query01
```

## Результаты

В первых трёх строках таблиц сравниваются две версии локального дерева с одной ревизией Nixpkgs. В последней строке база другая, это чистая `main` на `4211ecb`. Числа до и после стрелки показывают медианы. Время готовности по журналу (`Target`) точнее отражает момент запуска служб, чем первый успешный опрос из теста (`Probe`). Ускорение опроса тоже влияет на показатель Probe.

При статическом IPv4 медиана времени до `multi-user.target` снизилась с 5,94 до 5,66 с. При штатном DHCP результат зависит ещё и от времени получения адреса. Все 68 виртуальных машин при успешном опросе имели IPv4 и маршрут по умолчанию. Запуск графической сессии и время загрузки физического ПК в эти замеры не входят.

При откате на старое поколение dinit скрипт из этого поколения может зависнуть при перезапуске DHCP. Для возврата к такой версии выберите её при загрузке. Для отката без перезагрузки исправление порядка запуска служб нужно и в том поколении, к которому вы возвращаетесь.
