mod backend;
mod choices;
mod disk;
mod network;
mod plan;
mod preview;
mod security;
mod ui;

use std::{
    collections::BTreeMap,
    env, fs,
    path::Path,
    process::{Command, ExitCode},
};

use zeroize::Zeroizing;

use crate::{
    backend::{STABLE, UNSTABLE, flag},
    choices::{DESKTOPS, INITS, Item, KERNELS, KEYBOARDS, LOADERS, LOCALES, LOGINS, SHELLS},
    ui::{Choice, Field, Lang, Nav, Result, Ui},
};

const STEPS: &[(&str, &str)] = &[
    ("Welcome", "Приветствие"),
    ("Guide", "Справка"),
    ("Network", "Сеть"),
    ("Userspace", "Окружение"),
    ("Time zone", "Часовой пояс"),
    ("Language", "Язык"),
    ("Keyboard", "Клавиатура"),
    ("User", "Пользователь"),
    ("Release", "Выпуск"),
    ("Desktop", "Рабочий стол"),
    ("Login", "Вход"),
    ("Shell", "Оболочка"),
    ("Boot loader", "Загрузчик"),
    ("Kernel", "Ядро"),
    ("Init system", "Init-система"),
    ("Software", "Программы"),
    ("Profile", "Профиль"),
    ("Disk", "Диск"),
    ("Summary", "Итог"),
    ("Install", "Установка"),
];

#[derive(Default)]
struct Account {
    name: String,
    login: String,
    host: String,
    password: Zeroizing<String>,
    root_password: Zeroizing<String>,
    autologin: bool,
}

struct Plan {
    dry: bool,
    efi: bool,
    musl: bool,
    zone: String,
    account: Account,
    locale: usize,
    keyboard: usize,
    unstable: usize,
    desktop: usize,
    login: usize,
    shell: usize,
    loader: usize,
    kernel: usize,
    init: usize,
    unfree: usize,
    profile: usize,
    security: security::Selection,
    target: Option<disk::Target>,
    network: network::Network,
}

enum Stop {
    Navigate(Nav),
    Error(Box<dyn std::error::Error>),
}

impl From<Nav> for Stop {
    fn from(value: Nav) -> Self {
        Self::Navigate(value)
    }
}

impl From<Box<dyn std::error::Error>> for Stop {
    fn from(value: Box<dyn std::error::Error>) -> Self {
        Self::Error(value)
    }
}

fn choose(
    ui: &mut Ui,
    title: &str,
    intro: &str,
    options: &[Item],
    selected: usize,
) -> Result<std::result::Result<usize, Nav>> {
    let choices: Vec<_> = options
        .iter()
        .map(|option| option.choice(ui.lang))
        .collect();
    ui.menu(title, intro, &choices, selected)
}

fn profiles() -> impl Iterator<Item = &'static str> {
    option_env!("NIXITH_PROFILES")
        .unwrap_or("")
        .split('|')
        .filter(|s| !s.is_empty())
}

fn profile_choice(name: &'static str, lang: Lang) -> Choice<'static> {
    let builtin = option_env!("NIXITH_BUILTIN_PROFILES")
        .unwrap_or("")
        .split('|')
        .any(|item| item == name);
    let mut choice = Choice::from(name);
    if builtin {
        choice.detail = match name {
            "cybersecurity" => {
                choice.label = lang.t("cybersecurity", "кибербезопасность");
                lang.t(
                    "Incident response and local diagnostics. Choose groups for detection, logs, file integrity, backups and more. No services are started.",
                    "Локальная диагностика и реагирование на инциденты. Выберите группы для анализа событий, проверки файлов и восстановления данных. Службы не запускаются.",
                )
            }
            "developer" => lang.t(
                "Git, ripgrep, jq, GNU Make, GCC and Python 3.",
                "Git, ripgrep, jq, GNU Make, GCC и Python 3.",
            ),
            "gaming" => lang.t(
                "MangoHud, Gamescope and SuperTuxKart. Steam is optional and installed separately.",
                "MangoHud, Gamescope и SuperTuxKart. Steam можно установить отдельно.",
            ),
            _ => "",
        };
    }
    choice
}

impl Plan {
    fn profile_name(&self) -> &'static str {
        std::iter::once("")
            .chain(profiles())
            .nth(self.profile)
            .unwrap_or("")
    }

    fn new(dry: bool, efi: bool) -> Self {
        Self {
            dry,
            efi,
            musl: false,
            zone: "UTC".into(),
            account: Account {
                host: "nixith".into(),
                ..Account::default()
            },
            locale: 0,
            keyboard: 0,
            unstable: 0,
            desktop: 0,
            login: 0,
            shell: 0,
            loader: 0,
            kernel: 0,
            init: 0,
            unfree: 0,
            profile: 0,
            security: security::Selection::new(),
            target: None,
            network: network::Network::default(),
        }
    }

    fn skip(&self, step: usize) -> bool {
        if step == 3 && (!self.efi || !cfg!(target_arch = "x86_64")) {
            return true;
        }
        if self.musl {
            return matches!(step, 4..=6 | 8..=16);
        }
        (step == 10 && DESKTOPS[self.desktop].id == "none")
            || (step == 16 && profiles().next().is_none())
    }

    fn versions(&self) -> Option<BTreeMap<String, String>> {
        let json = if self.unstable == 0 {
            option_env!("NIXITH_VERSIONS_STABLE")
        } else {
            option_env!("NIXITH_VERSIONS_UNSTABLE")
        };
        json.map(|data| serde_json::from_str(data).expect("package versions generated by Nix"))
    }

    fn desktop_labels(&self, lang: Lang) -> Vec<String> {
        let versions = self.versions();
        DESKTOPS
            .iter()
            .map(|item| {
                let name = item.choice(lang).label;
                let Some(v) = &versions else {
                    return name.into();
                };
                match item.id {
                    "none" => name.into(),
                    "iwc-caelestia" => format!("IWC {} + Caelestia {}", v["iwc"], v["caelestia"]),
                    id => format!("{name} {}", v[id]),
                }
            })
            .collect()
    }

    fn kernels(&self) -> Vec<(usize, String)> {
        let versions = self.versions();
        KERNELS
            .iter()
            .enumerate()
            .filter_map(|(i, item)| {
                let Some(v) = &versions else {
                    return Some((i, item.name.into()));
                };
                let version = v.get(item.id).filter(|v| !v.is_empty())?;
                let display = match item.id {
                    "linuxPackages" | "linuxPackages_6_12" | "linuxPackages_6_6" => {
                        format!("Linux {version} LTS")
                    }
                    "linuxPackages_zen" => format!("Linux Zen {version}"),
                    "linuxPackages_xanmod_latest" => format!("Linux XanMod {version}"),
                    _ => format!("Linux {version}"),
                };
                Some((i, display))
            })
            .collect()
    }

    fn advance(&mut self, ui: &mut Ui) -> std::result::Result<(), Stop> {
        let l = ui.lang;
        let (en, ru) = STEPS[ui.step];
        let title = l.t(en, ru);
        match ui.step {
            0 => {
                let langs = ["English", "Русский"].map(|label| Choice {
                    label,
                    detail: "",
                    preview: "logo",
                });
                let intro = format!(
                    "NixithOS {STABLE}\nChoose the installer language.\nВыберите язык установщика."
                );
                let language = ui.menu(title, &intro, &langs, usize::from(l == Lang::Ru))??;
                ui.lang = if language == 1 { Lang::Ru } else { Lang::En };
            }
            1 => {
                let intro = l.t(
                    "Review the target in Summary. Partitioning starts only after your final confirmation.\nF3 enlarges screenshots. F1 opens the manual, and F2 opens a shell. Type exit to return.",
                    "Проверьте выбранный диск на экране «Итог». Разметка начнётся после окончательного подтверждения.\nF3 увеличивает снимки. F1 открывает руководство, F2 открывает консоль. Введите exit для возврата.");
                ui.menu(title, intro, &[l.t("Continue", "Продолжить").into()], 0)??;
            }
            2 => self.network.screen(ui, false, self.dry)??,
            3 => {
                let items = [Choice::from("glibc + GNU"), Choice::from("musl + BusyBox")];
                let musl = ui.menu(title,
                    l.t("Full system or minimal console (dinit, ash, US keyboard, UTC). The console requires x86-64 UEFI and erases the disk for unencrypted ext4.",
                        "Полная система или консоль (dinit, ash, раскладка US, UTC). Для консоли нужен x86-64 UEFI. Диск будет очищен под ext4 без шифрования."),
                    &items, usize::from(self.musl))?? == 1;
                if self.musl != musl {
                    self.target = None;
                    self.musl = musl;
                }
            }
            4 => {
                let zones = zones();
                let previous = zones
                    .iter()
                    .position(|zone| zone == &self.zone)
                    .unwrap_or(0);
                let items: Vec<_> = zones
                    .iter()
                    .map(|zone| Choice::from(zone.as_str()))
                    .collect();
                let i = ui.search(
                    title,
                    l.t(
                        "Type a city name to filter.",
                        "Введите название города для поиска.",
                    ),
                    &items,
                    previous,
                )??;
                self.zone.clone_from(&zones[i]);
            }
            5 => {
                self.locale = choose(
                    ui,
                    title,
                    l.t("System locale", "Язык системы"),
                    LOCALES,
                    self.locale,
                )??
            }
            6 => {
                let items: Vec<_> = KEYBOARDS.iter().map(|kb| Choice::from(kb.name)).collect();
                self.keyboard = ui.menu(
                    title,
                    l.t(
                        "Console and desktop keymap",
                        "Раскладка консоли и рабочего стола",
                    ),
                    &items,
                    self.keyboard,
                )??;
            }
            7 => self.account.edit(ui, self.musl)??,
            8 => {
                let releases = [
                    Choice {
                        label: STABLE,
                        detail: l.t(
                            "Stable packages used by the live image. Some options require a download.",
                            "Стабильные пакеты с установочного образа. Для некоторых вариантов потребуется сеть.",
                        ),
                        preview: "",
                    },
                    Choice {
                        label: UNSTABLE,
                        detail: l.t(
                            "Development packages. Requires a network connection. rEFInd is unavailable.",
                            "Ветка разработки. Нужен доступ к сети. Загрузчик rEFInd недоступен.",
                        ),
                        preview: "",
                    },
                ];
                let selected = loop {
                    let choice = ui.menu(
                        title,
                        l.t(
                            "Base packages for the installed system",
                            "База пакетов установленной системы",
                        ),
                        &releases,
                        self.unstable,
                    )??;
                    if choice == 0 || self.dry || self.network.online {
                        break choice;
                    }
                    ui.info(
                        title,
                        l.t(
                            "Connect to the network for unstable, or continue offline and choose stable.",
                            "Для unstable подключитесь к сети. Без подключения можно выбрать stable.",
                        ),
                    )?;
                    match self.network.screen(ui, false, false)? {
                        Ok(()) if self.network.online => break choice,
                        Ok(()) | Err(Nav::Back) => continue,
                        Err(nav) => return Err(nav.into()),
                    }
                };
                if selected != self.unstable {
                    if selected == 1 && LOADERS[self.loader].id == "refind" {
                        self.loader = 0;
                    }
                    self.kernel = 0;
                    self.unstable = selected;
                }
            }
            9 => {
                let labels = self.desktop_labels(l);
                let items: Vec<_> = DESKTOPS
                    .iter()
                    .zip(&labels)
                    .map(|(item, label)| Choice {
                        label,
                        ..item.choice(l)
                    })
                    .collect();
                self.desktop = ui.menu(title, "", &items, self.desktop)??;
            }
            10 => {
                let mut options: Vec<_> = LOGINS.iter().map(|item| item.choice(l)).collect();
                if DESKTOPS[self.desktop].id == "plasma" {
                    for choice in &mut options {
                        if choice.preview == "dm-sddm" {
                            choice.preview = "dm-sddm-plasma";
                        }
                    }
                }
                self.login = ui.menu(title, "", &options, self.login)??;
            }
            11 => self.shell = choose(ui, title, "", SHELLS, self.shell)??,
            12 => {
                if self.efi {
                    let loaders: Vec<_> = LOADERS
                        .iter()
                        .enumerate()
                        .filter(|(_, item)| self.unstable == 0 || item.id != "refind")
                        .collect();
                    let items: Vec<_> = loaders.iter().map(|(_, item)| item.choice(l)).collect();
                    let current = loaders
                        .iter()
                        .position(|(id, _)| *id == self.loader)
                        .unwrap_or(0);
                    self.loader = loaders[ui.menu(title, "UEFI", &items, current)??].0;
                } else {
                    ui.menu(
                        title,
                        l.t(
                            "The image booted in BIOS mode. NixithOS will use GRUB.",
                            "Образ загружен в режиме BIOS. NixithOS использует GRUB.",
                        ),
                        &[Choice {
                            preview: "boot-grub-bios",
                            ..Choice::from("GRUB")
                        }],
                        0,
                    )??;
                }
            }
            13 => {
                let kernels = self.kernels();
                let items: Vec<_> = kernels
                    .iter()
                    .map(|(index, name)| Choice {
                        label: name,
                        ..KERNELS[*index].choice(l)
                    })
                    .collect();
                let selected = kernels
                    .iter()
                    .position(|(id, _)| *id == self.kernel)
                    .unwrap_or(0);
                let i = ui.menu(title, "", &items, selected)??;
                self.kernel = kernels[i].0;
            }
            14 => self.init = choose(ui, title, "", INITS, self.init)??,
            15 => {
                let items = [
                    Choice::from(l.t("Free software", "Свободные программы")),
                    Choice::from(l.t("Allow unfree packages", "Разрешить несвободные пакеты")),
                ];
                self.unfree = ui.menu(
                    title,
                    l.t(
                        "This controls nixpkgs.config.allowUnfree.",
                        "Настраивает nixpkgs.config.allowUnfree.",
                    ),
                    &items,
                    self.unfree,
                )??;
            }
            16 => {
                let mut options = vec![Choice::from(
                    l.t("No extra profile", "Без дополнительного профиля"),
                )];
                options.extend(profiles().map(|name| profile_choice(name, l)));
                loop {
                    self.profile = ui.menu(
                        title,
                        l.t("Optional module added to the installed system. Extra packages may need a network connection.",
                            "Дополнительный модуль установленной системы. Для загрузки пакетов может потребоваться сеть."),
                        &options,
                        self.profile,
                    )??;
                    if !self.security.applies(self.profile_name()) {
                        break;
                    }
                    match self.security.choose(ui)? {
                        Ok(()) => break,
                        Err(Nav::Back) => continue,
                        Err(nav) => return Err(nav.into()),
                    }
                }
            }
            17 => {
                self.target = Some(disk::select(
                    ui,
                    self.efi,
                    self.dry,
                    self.musl,
                    self.target.as_ref(),
                )??)
            }
            18 => self.confirm(ui)?,
            _ => unreachable!("installation is handled after confirmation"),
        }
        Ok(())
    }

    fn confirm(&self, ui: &mut Ui) -> std::result::Result<(), Stop> {
        let l = ui.lang;
        let target = self
            .target
            .as_ref()
            .expect("target selected before summary");
        let account = if !self.musl && self.account.autologin {
            format!(
                "{} · {}",
                self.account.login,
                l.t("automatic login", "автовход")
            )
        } else {
            self.account.login.clone()
        };
        let summary = if self.musl {
            format!(
                "musl + BusyBox · dinit · ash · Limine UEFI\n{}\n{} / {}\n{}",
                target.description(l),
                self.account.host,
                self.account.login,
                l.t(
                    "Console only · US keyboard · UTC · no encryption",
                    "Консоль · клавиатура US · UTC · без шифрования"
                )
            )
        } else {
            [
                (l.t("Disk", "Диск"), target.description(l)),
                (
                    l.t("Release", "Выпуск"),
                    format!(
                        "{} · glibc + GNU",
                        if self.unstable == 0 { STABLE } else { UNSTABLE }
                    ),
                ),
                (
                    l.t("Computer and account", "Компьютер и пользователь"),
                    format!("{} / {account}", self.account.host),
                ),
                (
                    l.t(
                        "Locale, keyboard, time zone",
                        "Язык, раскладка, часовой пояс",
                    ),
                    format!(
                        "{} / {} / {}",
                        LOCALES[self.locale].id, KEYBOARDS[self.keyboard].id, self.zone
                    ),
                ),
                (
                    l.t("Desktop and login", "Рабочий стол и вход"),
                    format!(
                        "{} / {}",
                        self.desktop_labels(l)[self.desktop],
                        LOGINS[if DESKTOPS[self.desktop].id == "none" {
                            LOGINS.len() - 1
                        } else {
                            self.login
                        }]
                        .choice(l)
                        .label
                    ),
                ),
                (
                    l.t("Shell, init", "Оболочка, init"),
                    format!("{} / {}", SHELLS[self.shell].name, INITS[self.init].name),
                ),
                (
                    l.t("Kernel and boot loader", "Ядро и загрузчик"),
                    format!(
                        "{} / {}",
                        self.kernels()
                            .iter()
                            .find(|(i, _)| *i == self.kernel)
                            .map_or("Linux", |(_, name)| name),
                        if self.efi {
                            LOADERS[self.loader].name
                        } else {
                            "GRUB (BIOS)"
                        }
                    ),
                ),
                (
                    l.t("Profile", "Профиль"),
                    if self.profile == 0 {
                        "—".into()
                    } else if self.security.applies(self.profile_name()) {
                        self.security.summary(l)
                    } else {
                        self.profile_name().into()
                    },
                ),
                (
                    l.t("Unfree packages", "Несвободные пакеты"),
                    if self.unfree == 1 {
                        l.t("Allowed", "Разрешены")
                    } else {
                        l.t("Disabled", "Запрещены")
                    }
                    .into(),
                ),
            ]
            .map(|(key, value)| format!("{key} · {value}"))
            .join("\n")
        };
        let warning = if self.dry {
            l.t("Run the dry installation plan?", "Показать план установки?")
                .to_owned()
        } else if matches!(target.layout, disk::Layout::Existing(_)) {
            format!("{}\n{}", l.t("Format only the marked partitions and install? The EFI partition will be updated.",
                    "Форматировать указанные разделы и установить систему? Файлы загрузчика на EFI будут обновлены."),target.description(l))
        } else if matches!(target.layout, disk::Layout::Manual) {
            l.t(
                "Install into the file systems mounted at /mnt?",
                "Установить систему на файловые системы, смонтированные в /mnt?",
            )
            .into()
        } else {
            let path = &target.disk.as_ref().expect("automatic target disk").path;
            format!(
                "{} {path}.",
                l.t(
                    "The installer will erase every partition and all data on",
                    "Установщик сотрёт все разделы и данные на"
                )
            )
        };
        let options = [
            Choice::from(l.t("Back", "Назад")),
            Choice::from(l.t("Install", "Установить")),
        ];
        loop {
            ui.review(
                l.t("Review confirmation", "Проверьте параметры установки"),
                &summary,
            )??;
            match ui.menu(
                l.t("Confirm installation", "Подтверждение установки"),
                &warning,
                &options,
                0,
            )? {
                Ok(1) => break,
                Ok(_) | Err(Nav::Back) => {}
                Err(nav) => return Err(nav.into()),
            }
        }
        if !self.dry {
            target.verify(self.efi)?;
        }
        Ok(())
    }

    fn settings(&self) -> Result<backend::Settings> {
        let target = self
            .target
            .as_ref()
            .expect("target confirmed before installation");
        let kb = &KEYBOARDS[self.keyboard];
        let locale = LOCALES[self.locale].id;
        let root = if self.account.root_password.is_empty() {
            &self.account.password
        } else {
            &self.account.root_password
        };
        if self.musl {
            return Ok(vec![
                ("NI_USERSPACE", "musl".into()),
                ("NI_DISK", target.disk.as_ref().unwrap().path.clone()),
                ("NI_HOST", self.account.host.clone()),
                ("NI_USER", self.account.login.clone()),
                ("NI_FULLNAME", self.account.name.clone()),
                ("NI_ROOT_HASH", backend::hash(root, self.dry, true)?),
                (
                    "NI_USER_HASH",
                    backend::hash(&self.account.password, self.dry, true)?,
                ),
            ]);
        }
        let desktop = DESKTOPS[self.desktop].id;
        Ok(vec![
            ("NI_MODE", target.layout.mode().into()),
            ("NI_LAYOUT", target.layout.encode(target.disk.as_ref())?),
            (
                "NI_DISK_BYTES",
                target
                    .disk
                    .as_ref()
                    .map(|d| d.size.to_string())
                    .unwrap_or_default(),
            ),
            (
                "NI_DISK",
                target
                    .disk
                    .as_ref()
                    .map_or_else(String::new, |d| d.path.clone()),
            ),
            ("NI_USERSPACE", "glibc".into()),
            ("NI_FS", if target.btrfs { "btrfs" } else { "ext4" }.into()),
            ("NI_ENCRYPT", flag(!target.key.is_empty()).into()),
            ("NI_FIRMWARE", if self.efi { "efi" } else { "bios" }.into()),
            ("NI_TZ", self.zone.clone()),
            ("NI_LOCALE", locale.into()),
            (
                "NI_KB_LAYOUT",
                if kb.cyrillic {
                    format!("us,{}", kb.id)
                } else {
                    kb.id.into()
                },
            ),
            (
                "NI_KB_OPTIONS",
                if kb.cyrillic {
                    "grp:alt_shift_toggle"
                } else {
                    ""
                }
                .into(),
            ),
            ("NI_CONSOLE_KEYMAP", kb.console.into()),
            (
                "NI_CYRILLIC",
                flag(kb.cyrillic || ["ru", "uk", "be", "kk"].contains(&&locale[..2])).into(),
            ),
            ("NI_FULLNAME", self.account.name.clone()),
            ("NI_USER", self.account.login.clone()),
            ("NI_HOST", self.account.host.clone()),
            ("NI_AUTOLOGIN", flag(self.account.autologin).into()),
            (
                "NI_USER_HASH",
                backend::hash(&self.account.password, self.dry, false)?,
            ),
            ("NI_ROOT_HASH", backend::hash(root, self.dry, false)?),
            ("NI_DESKTOP", desktop.into()),
            (
                "NI_DM",
                if desktop == "none" {
                    "none"
                } else {
                    LOGINS[self.login].id
                }
                .into(),
            ),
            ("NI_SHELL", SHELLS[self.shell].id.into()),
            (
                "NI_LOADER",
                if self.efi {
                    LOADERS[self.loader].id
                } else {
                    "grub"
                }
                .into(),
            ),
            ("NI_KERNEL", KERNELS[self.kernel].id.into()),
            ("NI_INIT", INITS[self.init].id.into()),
            (
                "NI_CHANNEL",
                if self.unstable == 1 {
                    "unstable"
                } else {
                    "stable"
                }
                .into(),
            ),
            ("NI_PROFILE", self.profile_name().into()),
            ("NI_SECURITY_GROUPS", self.security.ids(self.profile_name())),
            ("NI_UNFREE", flag(self.unfree == 1).into()),
            ("NI_NM_KEEP", self.network.kept_files()),
        ])
    }
}

impl Account {
    fn edit(&mut self, ui: &mut Ui, musl: bool) -> Result<std::result::Result<(), Nav>> {
        let l = ui.lang;
        let yes_no = [l.t("No", "Нет"), l.t("Yes", "Да")];
        let mut identity = [
            Field::text(l.t("Full name", "Полное имя"), &self.name),
            Field::text(l.t("Login", "Логин"), &self.login),
            Field::text(l.t("Hostname", "Имя компьютера"), &self.host),
            Field::options(
                l.t("Automatic login", "Автоматический вход"),
                &yes_no,
                usize::from(self.autologin),
            ),
        ];
        let result = ui.form(l.t("User", "Пользователь"),
            l.t("Leave the login empty to derive it from your first name.", "Оставьте логин пустым, чтобы получить его из имени."),
            &mut identity[..if musl { 3 } else { 4 }], |f| {
                let login = suggested_login(&f[0].value, &f[1].value);
                let host = &f[2].value;
                if f[0].value.trim().is_empty() {
                    Some(l.t("Enter your name.", "Введите имя.").into())
                } else if !valid_login(&login) {
                    Some(l.t("Use a login of up to 31 lowercase ASCII letters, digits, hyphens or underscores.",
                        "Логин до 31 знака: строчные латинские буквы, цифры, дефис или подчёркивание.").into())
                } else if !valid_host(host) {
                    Some(l.t("Use a hostname of up to 63 lowercase ASCII letters, digits or hyphens.",
                        "Имя компьютера до 63 знаков: строчные латинские буквы, цифры или дефис.").into())
                } else { None }
            })?;
        if let Err(nav) = result {
            return Ok(Err(nav));
        }

        let [name, login, host, autologin] = identity;
        self.login = suggested_login(&name.value, &login.value);
        self.name = name.value.trim().into();
        self.host = host.value.to_string();
        self.autologin = autologin.selected == 1;

        let mut passwords = [
            Field::secret(l.t("Password", "Пароль"), &self.password),
            Field::secret(l.t("Confirm password", "Повторите пароль"), &self.password),
            Field::secret(l.t("Root password", "Пароль root"), &self.root_password),
            Field::secret(
                l.t("Confirm root password", "Повторите пароль root"),
                &self.root_password,
            ),
        ];
        let result = ui.form(
            l.t("Passwords", "Пароли"),
            l.t(
                "Leave the two root fields empty to use the account password for root.",
                "Если оставить оба поля root пустыми, будет использован пароль пользователя.",
            ),
            &mut passwords,
            |f| {
                if f[0].value.is_empty() {
                    Some(
                        l.t("Enter an account password.", "Введите пароль пользователя.")
                            .into(),
                    )
                } else if f[0].value != f[1].value || f[2].value != f[3].value {
                    Some(
                        l.t("The passwords do not match.", "Пароли не совпадают.")
                            .into(),
                    )
                } else if f[0].value.len() > 128 || f[2].value.len() > 128 {
                    Some(
                        l.t(
                            "Use a password of up to 128 bytes.",
                            "Используйте пароль длиной до 128 байт.",
                        )
                        .into(),
                    )
                } else {
                    None
                }
            },
        )?;
        if result.is_ok() {
            let [user, _, root, _] = passwords;
            self.password = user.value;
            self.root_password = root.value;
        }
        Ok(result)
    }
}

fn suggested_login(name: &str, manual: &str) -> String {
    if !manual.is_empty() {
        return manual.into();
    }
    const CYRILLIC: &str = "абвгдеёжзийклмнопрстуфхцчшщъыьэюяіїєў";
    const LATIN: &[&str] = &[
        "a", "b", "v", "g", "d", "e", "e", "zh", "z", "i", "y", "k", "l", "m", "n", "o", "p", "r",
        "s", "t", "u", "f", "h", "ts", "ch", "sh", "sch", "", "y", "", "e", "yu", "ya", "i", "i",
        "e", "u",
    ];
    let mut login = String::new();
    for letter in name
        .split_whitespace()
        .next()
        .unwrap_or_default()
        .to_lowercase()
        .chars()
    {
        if letter.is_ascii_alphanumeric() {
            login.push(letter);
        } else if let Some(i) = CYRILLIC.chars().position(|candidate| candidate == letter) {
            login.push_str(LATIN[i]);
        }
    }
    if login.starts_with(|c: char| c.is_ascii_digit()) {
        login.insert(0, 'u');
    }
    login.truncate(login.len().min(31));
    login
}

fn valid_login(login: &str) -> bool {
    login.len() <= 31
        && login.starts_with(|c: char| c.is_ascii_lowercase() || c == '_')
        && login
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '-'))
        && ![
            "root",
            "nixith",
            "nixos",
            "nobody",
            "tty",
            "daemon",
            "bin",
            "messagebus",
            "sshd",
            "nixbld",
        ]
        .contains(&login)
        && !login.starts_with("nixbld")
}

fn valid_host(host: &str) -> bool {
    !host.is_empty()
        && host.len() <= 63
        && !host.starts_with('-')
        && !host.ends_with('-')
        && host
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
}

fn zones() -> Vec<String> {
    let dir = env::var_os("TZDIR").unwrap_or_else(|| "/etc/zoneinfo".into());
    let data = fs::read_to_string(Path::new(&dir).join("zone1970.tab")).unwrap_or_default();
    let mut names: Vec<_> = data
        .lines()
        .filter(|line| !line.starts_with('#'))
        .filter_map(|line| line.split('\t').nth(2))
        .map(String::from)
        .collect();
    names.sort_unstable();
    names.insert(0, "UTC".into());
    names
}

fn run(lang: Lang, dry: bool, network_only: bool, efi: bool) -> Result<()> {
    let mut ui = Ui::new(
        lang,
        if network_only { &[] } else { STEPS },
        if network_only {
            "NixithOS · Network"
        } else {
            "NixithOS · Installer"
        },
    )?;
    let mut plan = Plan::new(dry, efi);
    if network_only {
        let _ = plan.network.screen(&mut ui, true, dry)?;
        return Ok(());
    }

    let mut step = 0;
    while step < STEPS.len() - 1 {
        ui.step = step;
        match plan.advance(&mut ui) {
            Ok(()) if step == STEPS.len() - 2 => {
                ui.step = step + 1;
                let settings = plan.settings()?;
                let key = plan
                    .target
                    .as_ref()
                    .expect("confirmed installation target")
                    .key
                    .clone();
                match backend::install(&mut ui, &settings, key, dry) {
                    Ok(backend::Outcome::Back) => {}
                    Ok(backend::Outcome::Exit) => break,
                    Ok(backend::Outcome::Reboot) => {
                        drop(ui);
                        let status = Command::new("reboot").status()?;
                        if !status.success() {
                            return Err(format!("reboot: {status}").into());
                        }
                        return Ok(());
                    }
                    Err(error) => {
                        let title = ui.lang.t("Installation error", "Ошибка установки");
                        ui.info(title, &error.to_string())?;
                    }
                }
            }
            Ok(()) => {
                step += 1;
                while plan.skip(step) {
                    step += 1;
                }
            }
            Err(Stop::Navigate(Nav::Back)) if step > 0 => {
                step -= 1;
                while plan.skip(step) {
                    step -= 1;
                }
            }
            Err(Stop::Navigate(Nav::Back)) => break,
            Err(Stop::Navigate(Nav::Quit)) => break,
            Err(Stop::Error(error)) => {
                let title = ui.lang.t("Error", "Ошибка");
                ui.info(title, &error.to_string())?;
            }
        }
    }
    let lang = ui.lang;
    drop(ui);
    println!(
        "{}",
        lang.t(
            "Start again with sudo nixith-installer.",
            "Для повторного запуска введите sudo nixith-installer."
        )
    );
    Ok(())
}

fn main() -> ExitCode {
    let name = env::args()
        .next()
        .unwrap_or_else(|| "nixith-installer".into());
    let mut network_only = name.ends_with("/nixith-net") || name == "nixith-net";
    let mut lang = if env::var("LANG").is_ok_and(|value| value.starts_with("ru")) {
        Lang::Ru
    } else {
        Lang::En
    };
    let mut dry = false;
    let mut firmware = None;
    for arg in env::args().skip(1) {
        match arg.as_str() {
            "--dry" => dry = true,
            "--net" => network_only = true,
            "--ru" => lang = Lang::Ru,
            "--firmware=uefi" => firmware = Some(true),
            "--firmware=bios" => firmware = Some(false),
            "--help" | "-h" => {
                println!("Usage: nixith-installer [--dry [--firmware=uefi|bios]] [--net] [--ru]");
                return ExitCode::SUCCESS;
            }
            "--version" => {
                println!(
                    "nixith-installer {} · NixithOS {STABLE}",
                    env!("CARGO_PKG_VERSION")
                );
                return ExitCode::SUCCESS;
            }
            _ => {
                eprintln!("Unknown option: {arg}");
                return ExitCode::from(2);
            }
        }
    }
    if firmware.is_some() && !dry {
        eprintln!("--firmware requires --dry");
        return ExitCode::from(2);
    }
    if !dry && !network_only && !rustix::process::geteuid().is_root() {
        eprintln!(
            "{}",
            lang.t(
                "Run sudo nixith-installer to install.",
                "Для установки запустите sudo nixith-installer."
            )
        );
        return ExitCode::FAILURE;
    }
    let efi = firmware.unwrap_or_else(|| Path::new("/sys/firmware/efi").exists());
    match run(lang, dry, network_only, efi) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}
