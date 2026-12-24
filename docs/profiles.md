# Installer profiles

[English](../README.md) · [Русский](../README.ru.md)

The installer asks about a profile after the unfree software choice. Skip it to keep just the packages from your other selections. A profile works independently of the desktop and init system.

| Selection | What gets added |
| --- | --- |
| No extra profile | Nothing |
| [developer](../profiles/developer.nix) | Git, ripgrep, jq, GNU Make, GCC and Python 3 |
| [gaming](../profiles/gaming.nix) | MangoHud, Gamescope and SuperTuxKart. Steam requires a separate opt-in. |
| [rednix](../profiles/rednix) | Local logs, file metadata, archives and process viewers |

Profile packages may need a network connection. Check the final plan with `nixith-installer --dry`. For a real installation the selected module goes to `/etc/nixith/profiles/<name>/default.nix` and `configuration.nix` imports the directory. Edit the copy or remove its import, then run `sudo nixith switch`.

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
