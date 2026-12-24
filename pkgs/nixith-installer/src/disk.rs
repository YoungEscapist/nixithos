mod layout;
pub use layout::Layout;

use std::{collections::HashSet, fs, path::Path, process::Command};

use serde_json::Value;
use zeroize::Zeroizing;

use crate::ui::{Choice, Field, Lang, Nav, Result, Ui};

#[derive(Clone, PartialEq, Eq)]
pub struct Disk {
    pub path: String,
    model: String,
    transport: String,
    serial: String,
    number: String,
    pub size: u64,
}

impl Disk {
    pub fn label(&self) -> String {
        let gib = self.size as f64 / (1_u64 << 30) as f64;
        let size = if gib < 1024.0 {
            format!("{gib:.1} GiB")
        } else {
            format!("{:.1} TiB", gib / 1024.0)
        };
        if self.model.is_empty() {
            format!("{} · {size}", self.path)
        } else {
            format!("{} · {size} · {}", self.path, self.model)
        }
    }

    fn detail(&self) -> String {
        [self.transport.as_str(), self.serial.as_str()]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join(" · ")
    }
}

pub struct Target {
    pub disk: Option<Disk>,
    pub layout: Layout,
    pub btrfs: bool,
    pub key: Zeroizing<String>,
}

impl Target {
    pub fn description(&self, lang: Lang) -> String {
        if matches!(self.layout, Layout::Manual) {
            let mount = lang.t("Manual mounts at /mnt", "Ручное монтирование в /mnt");
            return self
                .disk
                .as_ref()
                .map_or_else(|| mount.into(), |d| format!("{mount} · GRUB: {}", d.path));
        }
        let disk = self.disk.as_ref().expect("automatic target has a disk");
        if !matches!(self.layout, Layout::Whole) {
            return self.layout.description(lang, disk);
        }
        format!(
            "{} · {}{}",
            disk.label(),
            if self.btrfs { "btrfs" } else { "ext4" },
            if self.key.is_empty() { "" } else { " · LUKS2" }
        )
    }

    pub fn verify(&self, efi: bool) -> Result<()> {
        if let Some(selected) = &self.disk
            && !available()?.contains(selected)
        {
            return Err("The selected disk changed or is no longer available.".into());
        }
        if let Some(disk) = &self.disk {
            self.layout.verify(disk)?;
        }
        let manual = matches!(self.layout, Layout::Manual);
        let root = manual && mountpoint("/mnt");
        let esp = manual && efi && mountpoint("/mnt/boot");
        if !crate::plan::valid_layout(
            !manual,
            efi,
            !self.key.is_empty(),
            self.disk.is_some(),
            root,
            esp,
        ) {
            return Err("The disk layout or installation mounts are no longer valid.".into());
        }
        Ok(())
    }
}

fn clean(text: &str) -> String {
    text.trim().chars().filter(|c| !c.is_control()).collect()
}

fn run(name: &str, args: &[&str]) -> Result<String> {
    let output = Command::new(name).args(args).env("LC_ALL", "C").output()?;
    if !output.status.success() {
        return Err(format!("{name}: {}", String::from_utf8_lossy(&output.stderr).trim()).into());
    }
    Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

fn protected_disks() -> Result<HashSet<String>> {
    let mut disks = HashSet::new();
    for target in ["/iso", "/"] {
        let output = Command::new("findmnt")
            .args([
                "--noheadings",
                "--raw",
                "--output",
                "SOURCE",
                "--mountpoint",
                target,
            ])
            .output()?;
        if !output.status.success() {
            if target == "/iso" && output.status.code() == Some(1) {
                continue;
            }
            return Err(format!("findmnt could not inspect {target}").into());
        }
        let source = String::from_utf8(output.stdout)?;
        let source = source.trim().split('[').next().unwrap_or_default();
        if !source.starts_with("/dev/") {
            if target == "/iso" && source != "tmpfs" {
                return Err("Could not identify the device that contains the live image.".into());
            }
            continue;
        }
        let mut device = fs::canonicalize(source)?;
        // findiso mounts an ISO file through a loop device. Protect the file's disk as well.
        if device
            .file_name()
            .is_some_and(|name| name.to_string_lossy().starts_with("loop"))
        {
            let backing = Path::new("/sys/class/block")
                .join(device.file_name().unwrap())
                .join("loop/backing_file");
            let file = fs::read_to_string(backing)?;
            let backing = run(
                "findmnt",
                &[
                    "--noheadings",
                    "--raw",
                    "--output",
                    "SOURCE",
                    "--target",
                    file.trim(),
                ],
            )?;
            device = fs::canonicalize(backing.trim().split('[').next().unwrap_or_default())?;
        }
        for line in run(
            "lsblk",
            &[
                "--inverse",
                "--noheadings",
                "--raw",
                "--paths",
                "--output",
                "NAME,TYPE",
                "--",
                device.to_str().ok_or("Invalid device path")?,
            ],
        )?
        .lines()
        {
            if let Some(path) = line.strip_suffix(" disk") {
                disks.insert(path.to_owned());
            }
        }
        disks.insert(device.to_string_lossy().into_owned());
    }
    Ok(disks)
}

fn available() -> Result<Vec<Disk>> {
    let excluded = protected_disks()?;
    let output = run(
        "lsblk",
        &[
            "--nodeps",
            "--paths",
            "--bytes",
            "--json",
            "--output",
            "NAME,TYPE,RO,SIZE,MODEL,TRAN,SERIAL,MAJ:MIN",
        ],
    )?;
    let data: Value = serde_json::from_str(&output)?;
    let devices = data["blockdevices"]
        .as_array()
        .ok_or("lsblk returned no device list")?;
    Ok(devices
        .iter()
        .filter_map(|row| {
            let path = row["name"].as_str()?;
            let size = row["size"].as_u64()?;
            if !crate::plan::eligible(
                size,
                row["type"].as_str()? == "disk",
                !row["ro"].as_bool()?,
                excluded.contains(path),
                path.starts_with("/dev/"),
            ) {
                return None;
            }
            Some(Disk {
                path: path.into(),
                size,
                model: clean(row["model"].as_str().unwrap_or("")),
                transport: clean(row["tran"].as_str().unwrap_or("")),
                serial: clean(row["serial"].as_str().unwrap_or("")),
                number: row["maj:min"].as_str()?.into(),
            })
        })
        .collect())
}

fn mountpoint(path: &str) -> bool {
    Command::new("mountpoint")
        .args(["-q", path])
        .status()
        .is_ok_and(|s| s.success())
}

fn mounted(efi: bool) -> bool {
    mountpoint("/mnt") && (!efi || mountpoint("/mnt/boot"))
}

pub fn select(
    ui: &mut Ui,
    efi: bool,
    dry: bool,
    musl: bool,
    previous: Option<&Target>,
) -> Result<std::result::Result<Target, Nav>> {
    let l = ui.lang;
    let title = l.t("Disk", "Диск");
    loop {
        let mut disks = match if dry { Ok(Vec::new()) } else { available() } {
            Ok(disks) => disks,
            Err(error) => {
                if !dry {
                    ui.info(title, &error.to_string())?;
                }
                Vec::new()
            }
        };
        if dry {
            disks.push(Disk {
                path: "/dev/example".into(),
                model: l.t("Simulated disk", "Виртуальный диск").into(),
                transport: String::new(),
                serial: String::new(),
                number: String::new(),
                size: 32 << 30,
            });
        }
        let labels: Vec<_> = disks.iter().map(Disk::label).collect();
        let details: Vec<_> = disks.iter().map(Disk::detail).collect();
        let mut items: Vec<_> = labels
            .iter()
            .zip(&details)
            .map(|(label, detail)| Choice {
                label,
                detail,
                preview: "",
            })
            .collect();
        if !musl {
            items.push(l.t("Manual partitioning", "Ручная разметка").into());
        } else if items.is_empty() {
            ui.info(title, l.t("No available disks.", "Нет доступных дисков."))?;
            return Ok(Err(Nav::Back));
        }
        let index = previous
            .and_then(|m| {
                if matches!(m.layout, Layout::Manual) {
                    Some(disks.len())
                } else {
                    m.disk
                        .as_ref()
                        .and_then(|d| disks.iter().position(|i| i == d))
                }
            })
            .unwrap_or(0);
        let selected = match ui.menu(
            title,
            if musl {
                l.t(
                    "Erase disk · UEFI · ext4 without encryption",
                    "Очистка диска · UEFI · ext4 без шифрования",
                )
            } else {
                l.t(
                    "Choose a disk to plan partitions or use manual mounts at /mnt.",
                    "Выберите диск для разметки или смонтируйте разделы вручную в /mnt.",
                )
            },
            &items,
            index,
        )? {
            Ok(i) => i,
            Err(nav) => return Ok(Err(nav)),
        };
        if let Some(disk) = disks.get(selected) {
            if musl {
                return Ok(Ok(Target {
                    disk: Some(disk.clone()),
                    layout: Layout::Whole,
                    btrfs: false,
                    key: Zeroizing::new(String::new()),
                }));
            }
            let previous = previous.filter(|target| target.disk.as_ref() == Some(disk));
            loop {
                let layout = match layout::choose(
                    ui,
                    disk,
                    efi,
                    dry,
                    previous.map(|target| &target.layout),
                )? {
                    Ok(value) => value,
                    Err(Nav::Back) => break,
                    Err(nav) => return Ok(Err(nav)),
                };
                if !matches!(layout, Layout::Whole) {
                    return Ok(Ok(Target {
                        disk: Some(disk.clone()),
                        layout,
                        btrfs: false,
                        key: Zeroizing::new(String::new()),
                    }));
                }
                let filesystems = [
                    Choice {
                        label: "ext4",
                        detail: l.t(
                            "Standard Linux file system.",
                            "Стандартная файловая система Linux.",
                        ),
                        preview: "",
                    },
                    Choice {
                        label: "btrfs",
                        detail: l.t(
                            "Compression, subvolumes and snapshots.",
                            "Сжатие, подтома и снимки.",
                        ),
                        preview: "",
                    },
                ];
                let result = ui.menu(
                    l.t("File system", "Файловая система"),
                    "",
                    &filesystems,
                    usize::from(previous.is_some_and(|target| target.btrfs)),
                )?;
                let btrfs = match result {
                    Ok(i) => i == 1,
                    Err(Nav::Back) => continue,
                    Err(nav) => return Ok(Err(nav)),
                };
                let key = if efi {
                    let key = encryption(ui, previous.map_or("", |target| &target.key))?;
                    match key {
                        Ok(key) => key,
                        Err(Nav::Back) => continue,
                        Err(nav) => return Ok(Err(nav)),
                    }
                } else {
                    Zeroizing::new(String::new())
                };
                return Ok(Ok(Target {
                    disk: Some(disk.clone()),
                    layout: Layout::Whole,
                    btrfs,
                    key,
                }));
            }
            continue;
        }
        let manual = [
            Choice::from(l.t("Open a shell", "Открыть консоль")),
            Choice::from(l.t("Mounts are ready", "Разделы смонтированы")),
        ];
        let intro = if efi {
            l.t("Mount the target root at /mnt and format and mount the EFI system partition at /mnt/boot.",
                "Смонтируйте корень в /mnt, а отформатированный EFI-раздел в /mnt/boot.")
        } else {
            l.t("Mount the target root at /mnt. Choose a disk for BIOS GRUB on the next screen.",
                "Смонтируйте корень в /mnt. Диск для GRUB в режиме BIOS выбирается на следующем экране.")
        };
        loop {
            match ui.menu(title, intro, &manual, 1)? {
                Ok(0) => ui.shell()?,
                Ok(_) if !dry && !mounted(efi) => ui.info(title, intro)?,
                Ok(_) => {
                    let disk = if efi {
                        None
                    } else if disks.is_empty() {
                        ui.info(
                            title,
                            l.t(
                                "No disk is available for BIOS GRUB.",
                                "Нет диска для GRUB в режиме BIOS.",
                            ),
                        )?;
                        break;
                    } else {
                        match ui.menu(
                            l.t("Disk for GRUB", "Диск для GRUB"),
                            "",
                            &items[..disks.len()],
                            0,
                        )? {
                            Ok(i) => Some(disks[i].clone()),
                            Err(Nav::Back) => continue,
                            Err(nav) => return Ok(Err(nav)),
                        }
                    };
                    return Ok(Ok(Target {
                        disk,
                        layout: Layout::Manual,
                        btrfs: false,
                        key: Zeroizing::new(String::new()),
                    }));
                }
                Err(Nav::Back) => break,
                Err(nav) => return Ok(Err(nav)),
            }
        }
    }
}

fn encryption(ui: &mut Ui, previous: &str) -> Result<std::result::Result<Zeroizing<String>, Nav>> {
    let l = ui.lang;
    let items = [
        Choice::from(l.t("No encryption", "Без шифрования")),
        Choice::from(l.t(
            "Encrypt the system partition (LUKS2)",
            "Зашифровать системный раздел (LUKS2)",
        )),
    ];
    match ui.menu(
        l.t("Disk encryption", "Шифрование диска"),
        l.t(
            "The UEFI system partition stays readable by the firmware.",
            "Раздел EFI остаётся доступен прошивке.",
        ),
        &items,
        usize::from(!previous.is_empty()),
    )? {
        Ok(0) => return Ok(Ok(Zeroizing::new(String::new()))),
        Err(nav) => return Ok(Err(nav)),
        Ok(_) => {}
    }
    let mut fields = [
        Field::secret(l.t("Passphrase", "Парольная фраза"), previous),
        Field::secret(
            l.t("Confirm passphrase", "Повторите парольную фразу"),
            previous,
        ),
    ];
    let result = ui.form(l.t("Unlocking the disk", "Разблокировка диска"),
        l.t("Enter this passphrase at boot. Make sure you can type it with the chosen console keymap.",
            "Эту фразу нужно вводить при загрузке. Убедитесь, что её можно набрать в выбранной раскладке консоли."),
        &mut fields, |f| {
            if f[0].value.is_empty() { Some(l.t("Enter a passphrase.", "Введите парольную фразу.").into()) }
            else if f[0].value != f[1].value { Some(l.t("The passphrases differ.", "Парольные фразы не совпадают.").into()) }
            else { None }
        })?;
    let [key, _] = fields;
    Ok(result.map(|()| key.value))
}
