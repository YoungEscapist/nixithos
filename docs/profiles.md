# Installer profiles

[English](../README.md) · [Русский](../README.ru.md)

The installer asks about a profile after the unfree software choice. Skip it to keep just the packages from your other selections. A profile works independently of the desktop and init system.

| Selection | What gets added |
| --- | --- |
| No extra profile | Nothing |
| [Cybersecurity](../profiles/cybersecurity) | Choose among 11 groups of defensive tools based on RedNix |
| [developer](../profiles/developer.nix) | Git, ripgrep, jq, GNU Make, GCC and Python 3 |
| [gaming](../profiles/gaming.nix) | MangoHud, Gamescope and SuperTuxKart. Steam requires a separate opt-in. |
| [rednix](../profiles/rednix) | Local logs, file metadata, archives and process viewers |

Profile packages may need a network connection. Check the final plan with `nixith-installer --dry`. For a real installation the selected module goes to `/etc/nixith/profiles/<name>/default.nix` and `configuration.nix` imports the directory. Edit the copy or remove its import, then run `sudo nixith switch`.

## Cybersecurity

The **Cybersecurity** profile (`cybersecurity`) expands the small [rednix](#local-diagnostics-with-rednix) set. It includes all ten of its tools when fully selected. It follows [RedNix’s approach to category shells](https://github.com/redcode-labs/RedNix/blob/972180cc607a6d47d103e1a80ff0aebc2963bf21/README.md) with packages from your chosen NixithOS channel. The module adds programs only. It leaves services, user privileges and firewall rules unchanged.

1. Choose **glibc + GNU** and then **Profile → Cybersecurity**. All 75 tools are selected initially.
2. Use **↑↓** for descriptions and commands, **Space** to toggle a group and **A** to select or clear all. Confirm at least one group with **Enter**. **Esc** discards changes to the checklist.
3. Review the selection on the summary screen. For a practice run use `nixith-installer --dry`.

| Group | Task | Main commands |
| --- | --- | --- |
| `access` | Permissions, isolation and policy checks | getfacl, getfattr, bwrap, getcap, opa |
| `archives` | Archive listings and compression | 7zz, brotli, cpio, bsdtar, lz4, unzip, zip, zstd |
| `backup` | Backups and recovery | age, borg, par2, rdiff-backup, restic, rsync |
| `data` | JSON, YAML, CSV, XML and SQL | duckdb, gron, jc, jq, mlr, sqlite3, xmlstarlet, yq |
| `detection` | Local signatures and file events | aide, ausearch, clamscan, fswatch, inotifywait, yara |
| `files` | File formats and metadata | exiftool, exiv2, fd, file, jpeginfo, mediainfo, pngcheck, pdfinfo, qpdf |
| `integrity` | Checksums, signatures and changes | b3sum, difft, fsverity, hashdeep, minisign, rhash |
| `logs` | Logs and reporting | agrind, bat, goaccess, lnav, multitail, rg, tspin |
| `packages` | Component inventories, Nix builds and licences | cosign, nix-diff, nix-tree, nvd, reuse, syft |
| `recovery` | Copies of disk images | ddrescue, e2ls, dump.erofs, mdir, unsquashfs, testdisk |
| `system` | Processes, memory and storage | duf, htop, lsof, ncdu, procs, pstree, smemstat, pidstat |

Run `nixith-security` to list selected commands and `nixith-security detection` for one selected group. `nixith-security --check` checks command availability on PATH without executing tools. Supply [ClamAV signatures](https://docs.clamav.net/manual/Usage/SignatureManagement.html), local rules and any necessary baselines separately.

Try a shell from the checkout with `nix-shell -A cybersecurity.logs`, `nix-shell -A unstable.cybersecurity.logs` or `nix develop .#cybersecurity-logs`. Replace `logs` with another group ID or `all`. For a live shell with the whole toolkit, build `nix-build -A cybersecurity-iso` and press **F2** in that image's installer. This is separate from the profile selection for the target system. Installing other components may require downloads.

On an existing system, copy the [profile directory](../profiles/cybersecurity) to `/etc/nixith/profiles/cybersecurity` and add `./profiles/cybersecurity` to your existing imports. Flake users can import `nixithos.nixosModules.cybersecurity`. The installer records its selection in `/etc/nixith/configuration.nix`. For example, to keep just three groups, set the following option.

```nix
nixithos.profiles.cybersecurity.groups = [ "detection" "integrity" "logs" ];
```

Omit the option for all groups. Remove both the option and the import to uninstall. Check the configuration with `sudo nixith build`.

## Local diagnostics with rednix

The profile borrows [RedNix's idea of per-category shells](https://github.com/redcode-labs/RedNix/blob/972180cc607a6d47d103e1a80ff0aebc2963bf21/README.md) and a [selection of packages](https://github.com/redcode-labs/RedNix/blob/972180cc607a6d47d103e1a80ff0aebc2963bf21/packages.nix). NixithOS adds jq and lnav for logs. All packages come from your selected Nixpkgs revision. The module only changes `environment.systemPackages`. It starts no services and leaves the firewall and user permissions alone.

Try a group from the root of the current checkout. The shell adds tools to your path for the session. Type `exit` to leave it.

| Group | Packages | Temporary shell |
| --- | --- | --- |
| `files` | Exiv2, fd, file, unzip | `nix-shell -A rednix.files` |
| `logs` | bat, jq, lnav, ripgrep | `nix-shell -A rednix.logs` |
| `system` | htop, procs | `nix-shell -A rednix.system` |

For flakes, use `nix develop .#rednix-logs`, `nix develop .#rednix-files` or `nix develop .#rednix-system`. Use `nix-shell -A unstable.rednix.logs` for the unstable channel. These shells are ordinary development environments with the permissions of your user.

Choose `rednix` during a glibc installation to include all three groups. On an existing system, copy the [whole directory](../profiles/rednix) to `/etc/nixith/profiles/rednix` and add `./profiles/rednix` to the existing `imports` list. If you already use a flake input named `nixithos`, you can import `nixithos.nixosModules.rednix` directly. Older ISOs may lack the menu entry. To keep only selected groups, add this line to `/etc/nixith/configuration.nix` and run `sudo nixith build` to check the configuration.

```nix
nixithos.profiles.rednix.groups = [ "files" "logs" ];
```

Choose at least one group. To remove the profile, remove both the option and the import. Run `sudo nixith boot` when you want the change to take effect on the next boot.

## Build a custom ISO

Only include trusted modules. Anyone with the image can read the entire profile, including hidden files. Keep credentials and machine-specific private settings out of it.

In a clean checkout, save this as `workshop/default.nix`.

```nix
{ pkgs, ... }: {
  environment.systemPackages = [ pkgs.helix pkgs.git ];
  environment.etc."workshop.txt".source = ./welcome.txt;
}
```

Save the image definition as `workshop-iso.nix` in the repository root.

```nix
let
  project = import ./. { };
  image = project.eval {
    modules = [
      ./images/iso.nix
      {
        nixithos.installer.profiles = (import ./profiles) // {
          workshop = ./workshop;
        };
      }
    ];
  };
in image.config.system.build.isoImage
```

```sh
echo "Welcome to the workshop" > workshop/welcome.txt
nix-build workshop-iso.nix
ls result/iso
```

For the desktop edition change `./images/iso.nix` to `./images/graphical.nix`. A standalone file like `./tools.nix` also works. Use a directory with `default.nix` for relative imports or extra files. Symlinks are rejected. Names start with a lowercase ASCII letter and contain up to 48 lowercase letters, digits, underscores or hyphens. To supply only your own profiles, omit `(import ./profiles) //`.

## По-русски

После выбора несвободных пакетов можно добавить один профиль. По умолчанию дополнительные пакеты не устанавливаются. Для рабочего стола и системы инициализации есть отдельные шаги. Пробный запуск доступен через `nixith-installer --dry`.

### Кибербезопасность

Профиль `cybersecurity` расширяет лёгкий `rednix`. В полном наборе есть все десять его утилит. В установщике выберите **glibc + GNU → Профиль → Кибербезопасность**. Изначально отмечены все 75 инструментов. Стрелки показывают описание и команды, пробел переключает группу, **A** отмечает всё или снимает все отметки. Оставьте хотя бы одну группу. **Enter** подтверждает выбор, **Esc** отменяет изменения. Выбранные группы появятся на экране «Итог».

[В таблице выше](#cybersecurity) перечислены все команды. Группы `access`, `detection` и `integrity` нужны для работы с правами, событиями и целостностью файлов. Для анализа журналов и таблиц подойдут `logs` и `data`. В `files` и `archives` собраны утилиты для метаданных и архивов. В `packages` можно проверить состав программ, в `system` посмотреть процессы и память. Группы `backup` и `recovery` предназначены для резервных копий и образов дисков.

* `nixith-security` перечислит установленные группы. Команда `nixith-security logs` покажет описание выбранной группы.
* `nixith-security --check` проверит наличие команд в PATH без их запуска. Профиль не включает фоновые службы и не меняет сетевые правила или права доступа. Подготовьте [базу ClamAV](https://docs.clamav.net/manual/Usage/SignatureManagement.html), правила и эталонные данные отдельно.
* Для временного окружения из корня проекта выполните `nix-shell -A cybersecurity.logs`, `nix-shell -A unstable.cybersecurity.logs` или `nix develop .#cybersecurity-logs`. Вместо `logs` можно подставить другую группу или `all`.
* Для сборки live-образа выполните `nix-build -A cybersecurity-iso`. На этом образе **F2** открывает консоль со всеми инструментами без сети. Состав устанавливаемой системы по-прежнему выбирается отдельно. Для загрузки других компонентов может понадобиться интернет.

Если система уже установлена, скопируйте [весь каталог](../profiles/cybersecurity) в `/etc/nixith/profiles/cybersecurity` и добавьте `./profiles/cybersecurity` к имеющимся импортам. Вариант для flakes — `nixithos.nixosModules.cybersecurity`. Набор можно изменить в `/etc/nixith/configuration.nix` через параметр `nixithos.profiles.cybersecurity.groups` из примера выше. Без него подключаются все группы. Для отключения уберите параметр и импорт. Проверьте конфигурацию командой `sudo nixith build`.

### Локальная диагностика с rednix

Профиль использует идею отдельных окружений и часть пакетов [RedNix](https://github.com/redcode-labs/RedNix/blob/972180cc607a6d47d103e1a80ff0aebc2963bf21/README.md). Для работы с журналами добавлены jq и lnav. Пакеты берутся из закреплённой версии Nixpkgs. Профиль не запускает службы и не меняет сетевые правила или права доступа.

Из корня репозитория запустите одну из команд. Для выхода введите `exit`.

| Команда | Назначение |
| --- | --- |
| `nix-shell -A rednix.files` | Поиск файлов, просмотр типов, метаданных и содержимого ZIP |
| `nix-shell -A rednix.logs` | Чтение журналов и поиск по тексту и JSON |
| `nix-shell -A rednix.system` | Просмотр процессов через htop и procs |

С flakes используйте `nix develop .#rednix-logs`, `nix develop .#rednix-files` или `nix develop .#rednix-system`. Для нестабильного канала подойдёт `nix-shell -A unstable.rednix.logs`. Эти окружения работают с правами текущего пользователя.

В установщике с glibc выберите профиль `rednix`. По умолчанию он добавит все три группы. Если система уже установлена или в старом ISO этого пункта нет, скопируйте [каталог целиком](../profiles/rednix) в `/etc/nixith/profiles/rednix` и добавьте `./profiles/rednix` в список `imports` файла `/etc/nixith/configuration.nix`.

Если NixithOS уже подключена к вашему flake как вход `nixithos`, можно подключить модуль `nixithos.nixosModules.rednix` без копирования файлов.

Чтобы оставить только инструменты для файлов и журналов, добавьте в тот же файл строку `nixithos.profiles.rednix.groups = [ "files" "logs" ];`. Нужна хотя бы одна группа. Для отключения уберите опцию и импорт. Проверьте конфигурацию командой `sudo nixith build`. Команда `sudo nixith boot` выберет новое поколение для следующей загрузки.

### Свой профиль

Пример выше добавляет к стандартным профилям вариант `workshop` с Helix, Git и файлом приветствия. Создайте каталог `workshop`, сохраните первый фрагмент в `workshop/default.nix`, второй в `workshop-iso.nix` в корне проекта и выполните три команды из примера. Для графического образа используйте `./images/graphical.nix`.

Весь каталог попадает в образ. Не помещайте туда секреты и символические ссылки. После установки редактируйте копию в `/etc/nixith/profiles/workshop`. Чтобы отключить профиль, удалите его импорт из `/etc/nixith/configuration.nix` и выполните `sudo nixith switch`.
