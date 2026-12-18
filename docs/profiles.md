# Installer profiles

[English](../README.md) · [Русский](../README.ru.md)

The installer asks about a profile after the unfree software choice. Skip it to keep just the packages from your other selections. A profile works independently of the desktop and init system.

| Selection | What gets added |
| --- | --- |
| No extra profile | Nothing |
| [developer](../profiles/developer.nix) | Git, ripgrep, jq, GNU Make, GCC and Python 3 |
| [gaming](../profiles/gaming.nix) | MangoHud, Gamescope and SuperTuxKart. Steam requires a separate opt-in. |

Profile packages may need a network connection. Check the final plan with `nixith-installer --dry`. For a real installation the selected module goes to `/etc/nixith/profiles/<name>/default.nix` and `configuration.nix` imports the directory. Edit the copy or remove its import, then run `sudo nixith switch`.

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

Пример выше добавляет в оба стандартных профиля третий вариант `workshop` с Helix, Git и файлом приветствия. Создайте каталог `workshop`, сохраните первый фрагмент в `workshop/default.nix`, второй в `workshop-iso.nix` в корне проекта и выполните три команды из примера. Для графического образа используйте `./images/graphical.nix`.

Весь каталог попадает в образ. Не помещайте туда секреты и символические ссылки. После установки редактируйте копию в `/etc/nixith/profiles/workshop`. Чтобы отключить профиль, удалите его импорт из `/etc/nixith/configuration.nix` и выполните `sudo nixith switch`.
