// Edits are in memory until the final review and confirmation. No partition
// utility runs while the user is changing the layout.
use super::{Disk, run};
use crate::ui::{Choice, Field, Lang, Nav, Result, Ui};
use serde_json::Value;

const MIB: u64 = 1 << 20;
const ESP: &str = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b";
const NAMES: [&str; 4] = ["root", "home", "nix", "swap"];
const MOUNTS: [&str; 4] = ["/", "/home", "/nix", "swap"];
const FS: [&str; 2] = ["ext4", "btrfs"];

fn size(mib: u64) -> String {
    if mib >= 1024 && !mib.is_multiple_of(1024) {
        format!("{:.2} GiB", mib as f64 / 1024.0)
    } else if mib.is_multiple_of(1024) {
        format!("{} GiB", mib / 1024)
    } else {
        format!("{mib} MiB")
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Amount {
    Fill,
    Fixed(u64),
}

impl Amount {
    fn parse(text: &str) -> Option<Self> {
        let lower = text.trim().to_ascii_lowercase();
        if lower == "*" {
            return Some(Self::Fill);
        }
        if lower.is_empty() {
            return Some(Self::Fixed(0));
        }
        let (digits, suffix) = lower.split_at(
            lower
                .find(|c: char| !c.is_ascii_digit())
                .unwrap_or(lower.len()),
        );
        let scale = match suffix.trim() {
            "" | "g" | "gib" => 1024,
            "m" | "mib" => 1,
            "t" | "tib" => 1024 * 1024,
            _ => return None,
        };
        digits
            .parse::<u64>()
            .ok()?
            .checked_mul(scale)
            .map(Self::Fixed)
    }

    fn input(self) -> String {
        match self {
            Self::Fixed(0) => String::new(),
            Self::Fixed(n) if n.is_multiple_of(1024) => (n / 1024).to_string(),
            Self::Fixed(n) => format!("{n}M"),
            Self::Fill => "*".into(),
        }
    }
}

#[derive(Clone, Copy)]
pub struct Split {
    sizes: [Amount; 4],
    fs: [usize; 4],
}

impl Default for Split {
    fn default() -> Self {
        Self {
            sizes: [
                Amount::Fill,
                Amount::Fixed(0),
                Amount::Fixed(0),
                Amount::Fixed(0),
            ],
            fs: [0; 4],
        }
    }
}

impl Split {
    fn filesystem(&self, i: usize) -> &'static str {
        if i == 3 { "swap" } else { FS[self.fs[i]] }
    }

    fn resolve(
        &self,
        total: u64,
        efi: bool,
        l: Lang,
    ) -> std::result::Result<([u64; 4], u64), &'static str> {
        // Leave the first and last MiB for alignment and both GPT headers.
        let mut free = (total / MIB).saturating_sub(2 + if efi { 1024 } else { 1 });
        let mut result = [0; 4];
        let mut fill = None;
        for (i, &amount) in self.sizes.iter().enumerate() {
            match amount {
                Amount::Fill if fill.is_some() => {
                    return Err(l.t(
                        "Only one partition can use all remaining space.",
                        "Только один раздел может занять остаток диска.",
                    ));
                }
                Amount::Fill => fill = Some(i),
                Amount::Fixed(n) => {
                    free = free.checked_sub(n).ok_or(l.t(
                        "These partitions exceed the disk capacity.",
                        "Не хватает места на диске.",
                    ))?;
                    result[i] = n;
                }
            }
        }
        if let Some(i) = fill {
            if free == 0 {
                return Err(l.t(
                    "There is no space left for *.",
                    "Для раздела со * не осталось места.",
                ));
            }
            result[i] = free;
            free = 0;
        }
        if result[0] < 2048 {
            return Err(l.t(
                "Reserve at least 2 GiB for /. A desktop needs more space.",
                "Для / нужно хотя бы 2 ГиБ. Рабочему столу понадобится больше места.",
            ));
        }
        if result[1..].iter().any(|&v| v != 0 && v < 64) {
            return Err(l.t(
                "Extra partitions need at least 64 MiB each.",
                "Дополнительный раздел должен занимать хотя бы 64 МиБ.",
            ));
        }
        if (1..=2).any(|i| (1..128).contains(&result[i]) && self.filesystem(i) == "btrfs") {
            return Err(l.t(
                "Reserve at least 128 MiB for each Btrfs partition.",
                "Разделу Btrfs нужно хотя бы 128 МиБ.",
            ));
        }
        Ok((result, free))
    }

    fn edit(
        mut self,
        ui: &mut Ui,
        disk: &Disk,
        efi: bool,
    ) -> Result<std::result::Result<Self, Nav>> {
        let l = ui.lang;
        let mut selected = 1;
        loop {
            let allocation = self.resolve(disk.size, efi, l);
            let mut labels = Vec::new();
            for (i, mount) in MOUNTS.iter().enumerate() {
                let column = match self.sizes[i] {
                    Amount::Fixed(0) => l.t("Not used", "Не используется").into(),
                    Amount::Fill => match &allocation {
                        Ok((n, _)) if i == 3 => format!("{}  *", size(n[i])),
                        Ok((n, _)) => format!("{:<11} {}  *", size(n[i]), self.filesystem(i)),
                        Err(_) => "*".into(),
                    },
                    Amount::Fixed(mib) if i == 3 => size(mib),
                    Amount::Fixed(mib) => format!("{:<11} {}", size(mib), self.filesystem(i)),
                };
                labels.push(format!("{mount:<7} {column}"));
            }
            labels.push(l.t("Use this layout", "Принять разметку").to_owned());
            let hints=[
                l.t("System files. Keep * here to give the system all space left after the other partitions.","Системные файлы. Оставьте *, чтобы отдать системе всё место после других разделов."),
                l.t("Separate personal files from the system. Leave empty to store them on /.","Личные файлы на отдельном разделе. Оставьте поле пустым, чтобы хранить их на /."),
                l.t("Space for Nix packages and system generations. Leave empty to use /.","Пакеты и поколения системы. Оставьте поле пустым, чтобы хранить их на /."),
                l.t("Optional disk swap in addition to zram. Leave empty to use zram only.","Дисковая подкачка в дополнение к zram. Оставьте поле пустым для работы только с zram."),
                l.t("Review the full plan on the next screen. Nothing is written until you confirm installation.","Проверьте план на следующем экране. Запись начнётся только после подтверждения установки."),
            ];
            let items: Vec<_> = labels
                .iter()
                .zip(hints)
                .map(|(label, detail)| Choice {
                    label,
                    detail,
                    preview: "",
                })
                .collect();
            let status = match allocation {
                Ok((_, free)) => format!(
                    "{} {}   ·   {} {}",
                    l.t("Allocated", "Распределено"),
                    size((disk.size / MIB).saturating_sub(free + 2)),
                    l.t("Unallocated", "Свободно"),
                    size(free)
                ),
                Err(error) => error.to_string(),
            };
            let boot = if efi {
                "/boot  1 GiB  FAT32"
            } else {
                "BIOS  1 MiB  GRUB"
            };
            let intro = format!(
                "{} · GPT · {boot}\n{status}\n{}",
                disk.label(),
                l.t(
                    "New table, no encryption. All data on this disk will be erased after confirmation.",
                    "Новая таблица без шифрования. После подтверждения диск будет очищен."
                )
            );
            selected = match ui.menu(
                l.t("Partition sizes", "Размеры разделов"),
                &intro,
                &items,
                selected,
            )? {
                Ok(i) => i,
                Err(nav) => return Ok(Err(nav)),
            };
            if selected == 4 {
                if let Err(message) = allocation {
                    ui.info(l.t("Check sizes", "Проверьте размеры"), message)?;
                    continue;
                }
                return Ok(Ok(self));
            }
            let title = format!("{} · {}", disk.path, MOUNTS[selected]);
            let mut fields = vec![Field::text(
                l.t("Size", "Размер"),
                &self.sizes[selected].input(),
            )];
            if selected != 3 {
                fields.push(Field::options(
                    l.t("File system", "Файловая система"),
                    &FS,
                    self.fs[selected],
                ));
            }
            let edit=ui.form(&title,l.t(
                "Enter a size in GiB (8 or 8G), MiB (512M) or * for remaining space. Clear an optional size to remove it. Ctrl+U clears the field.",
                "Введите размер в ГиБ (8 или 8G), МиБ (512M) или * для остатка. Пустое поле убирает дополнительный раздел. Ctrl+U очищает поле."),
                &mut fields,|f| match Amount::parse(&f[0].value) {
                    None=>Some(l.t("Enter a whole number or *.","Введите целое число или *.").into()),
                    Some(Amount::Fixed(0)) if selected==0=>Some(l.t("The root partition is required.","Нужен корневой раздел.").into()),
                    _=>None,
                })?;
            match edit {
                Ok(()) => {
                    self.sizes[selected] = Amount::parse(&fields[0].value).unwrap();
                    if selected != 3 {
                        self.fs[selected] = fields[1].selected;
                    }
                }
                Err(Nav::Back) => continue,
                Err(nav) => return Ok(Err(nav)),
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Partition {
    index: u32,
    bytes: u64,
    uuid: String,
    fs: String,
    esp: bool,
    busy: bool,
}

fn path(disk: &str, index: u32) -> String {
    let p = if disk.ends_with(|c: char| c.is_ascii_digit()) {
        "p"
    } else {
        ""
    };
    format!("{disk}{p}{index}")
}

fn partitions(d: &Disk, dry: bool) -> Result<Vec<Partition>> {
    if dry {
        return Ok([(1, 1024, "vfat"), (2, 16384, "ext4"), (3, 15358, "ext4")]
            .into_iter()
            .map(|(index, mib, fs)| Partition {
                index,
                bytes: mib * MIB,
                uuid: format!("12345678-abcd-4123-a456-{index:012}"),
                fs: fs.into(),
                esp: index == 1,
                busy: false,
            })
            .collect());
    }
    let text = run(
        "lsblk",
        &[
            "--json",
            "--bytes",
            "--paths",
            "--output",
            "NAME,TYPE,PARTN,SIZE,FSTYPE,PARTTYPE,PARTUUID,RO,MOUNTPOINTS,PTTYPE",
            "--",
            &d.path,
        ],
    )?;
    parse(&text, &d.path)
}

fn parse(text: &str, disk: &str) -> Result<Vec<Partition>> {
    let data: Value = serde_json::from_str(text)?;
    let parent = &data["blockdevices"][0];
    if parent["name"] != disk || parent["type"] != "disk" || parent["pttype"] != "gpt" {
        return Ok(Vec::new());
    }
    Ok(parent["children"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|row| {
            let index = u32::try_from(row["partn"].as_u64()?).ok()?;
            if index == 0
                || index > 128
                || row["type"] != "part"
                || row["name"] != path(disk, index)
            {
                return None;
            }
            let uuid = row["partuuid"].as_str()?.to_ascii_lowercase();
            if uuid.len() != 36 || !uuid.bytes().all(|c| c.is_ascii_hexdigit() || c == b'-') {
                return None;
            }
            let busy = row["ro"] != false
                || row["children"].as_array().is_some_and(|v| !v.is_empty())
                || !row["mountpoints"]
                    .as_array()
                    .is_some_and(|v| v.iter().all(Value::is_null));
            Some(Partition {
                index,
                uuid,
                busy,
                bytes: row["size"].as_u64()?,
                fs: row["fstype"].as_str().unwrap_or("").into(),
                esp: row["parttype"]
                    .as_str()
                    .is_some_and(|s| s.eq_ignore_ascii_case(ESP)),
            })
        })
        .collect())
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Use(&'static str, &'static str);

impl Use {
    const SKIP: Self = Self("", "");
    fn label(self, l: Lang) -> String {
        let mount = match self.0 {
            "root" => "/",
            "home" => "/home",
            "nix" => "/nix",
            "boot" => "/boot",
            "swap" => return l.t("swap · format", "swap · форматировать").into(),
            _ => return l.t("Skip", "Пропустить").into(),
        };
        if self.1 == "keep" {
            format!("{mount} · {}", l.t("keep contents", "сохранить данные"))
        } else {
            format!("{mount} · {} {}", l.t("format", "форматировать"), self.1)
        }
    }
}

fn actions(p: &Partition) -> Vec<Use> {
    let mut list = vec![Use::SKIP];
    if p.busy {
        return list;
    }
    if p.esp {
        if p.fs == "vfat" {
            list.push(Use("boot", "keep"));
        }
        return list;
    }
    if p.bytes < 64 * MIB {
        return list;
    }
    if p.bytes >= 2048 * MIB {
        list.extend([Use("root", "ext4"), Use("root", "btrfs")]);
    }
    if matches!(p.fs.as_str(), "ext4" | "btrfs") {
        list.push(Use("home", "keep"));
    }
    for mount in ["home", "nix"] {
        list.push(Use(mount, "ext4"));
        if p.bytes >= 128 * MIB {
            list.push(Use(mount, "btrfs"));
        }
    }
    list.push(Use("swap", "swap"));
    list
}

type Assignment = Vec<(Partition, Use)>;

fn assign(
    ui: &mut Ui,
    d: &Disk,
    dry: bool,
    old: Option<&Assignment>,
) -> Result<std::result::Result<Assignment, Nav>> {
    let l = ui.lang;
    let title = l.t("Existing GPT partitions", "Существующие разделы GPT");
    let parts = partitions(d, dry)?;
    if !parts.iter().any(|p| p.esp && p.fs == "vfat" && !p.busy) {
        ui.info(title,l.t("An unmounted FAT EFI system partition is required. For other layouts use manual mounts.",
            "Нужен несмонтированный EFI-раздел с FAT. Для других схем используйте ручное монтирование."))?;
        return Ok(Err(Nav::Back));
    }
    let mut plan: Assignment = parts
        .into_iter()
        .map(|p| {
            let selected = old
                .and_then(|rows| rows.iter().find(|(prev, _)| *prev == p))
                .map_or(Use::SKIP, |(_, u)| *u);
            (p, selected)
        })
        .collect();
    let mut at = 0;
    loop {
        let mut labels: Vec<_> = plan
            .iter()
            .map(|(p, u)| {
                let fs = if p.fs.is_empty() {
                    "—"
                } else {
                    p.fs.as_str()
                };
                let action = if p.busy {
                    l.t("In use", "Занят").into()
                } else {
                    u.label(l)
                };
                format!(
                    "{} · {} · {fs}   {action}",
                    path(&d.path, p.index),
                    size(p.bytes / MIB)
                )
            })
            .collect();
        labels.push(l.t("Use these partitions", "Принять назначение").into());
        let choices: Vec<_> = labels.iter().map(|v| Choice::from(v.as_str())).collect();
        at=match ui.menu(title,
            l.t("Assign / and /boot. Only rows marked format will be erased. The EFI partition keeps its files. The partition table stays unchanged.",
                "Назначьте / и /boot. Будут очищены только строки с пометкой «форматировать». Файлы EFI и таблица разделов сохранятся."),
            &choices,at)? {
                Ok(i)=>i, Err(nav)=>return Ok(Err(nav)),
            };
        if at == plan.len() {
            if ["boot", "root"]
                .iter()
                .all(|r| plan.iter().any(|(_, u)| u.0 == *r))
            {
                return Ok(Ok(plan));
            }
            ui.info(
                title,
                l.t(
                    "Choose both / and /boot.",
                    "Назначьте оба раздела, / и /boot.",
                ),
            )?;
            continue;
        }
        let (p, current) = &plan[at];
        if p.busy {
            ui.info(
                title,
                l.t(
                    "This partition is read-only, mounted or in use.",
                    "Раздел занят, смонтирован или доступен только для чтения.",
                ),
            )?;
            continue;
        }
        let options = actions(p);
        let labels: Vec<_> = options.iter().map(|u| u.label(l)).collect();
        let items: Vec<_> = labels.iter().map(|v| Choice::from(v.as_str())).collect();
        let selection = options
            .iter()
            .position(|u| u == current)
            .unwrap_or_default();
        match ui.menu(
            &path(&d.path, p.index),
            l.t(
                "Choose a mount point and an action.",
                "Выберите точку монтирования и действие.",
            ),
            &items,
            selection,
        )? {
            Ok(i) => {
                let action = options[i];
                if action != Use::SKIP
                    && plan
                        .iter()
                        .enumerate()
                        .any(|(j, (_, u))| j != at && u.0 == action.0)
                {
                    ui.info(
                        title,
                        l.t(
                            "Already assigned. Set the other row to Skip first.",
                            "Назначение занято. Сначала выберите «Пропустить» в другой строке.",
                        ),
                    )?;
                } else {
                    plan[at].1 = action;
                }
            }
            Err(Nav::Back) => continue,
            Err(nav) => return Ok(Err(nav)),
        }
    }
}

#[derive(Clone)]
pub enum Layout {
    Whole,
    Manual,
    Split(Split, bool),
    Existing(Assignment),
}

impl Layout {
    pub fn mode(&self) -> &'static str {
        match self {
            Self::Whole => "erase",
            Self::Manual => "manual",
            Self::Split(..) => "split",
            Self::Existing(_) => "existing",
        }
    }
    pub fn description(&self, l: Lang, d: &Disk) -> String {
        let mut lines = vec![d.label()];
        match self {
            Self::Split(s, efi) => {
                lines.push(
                    if *efi {
                        "  /boot · FAT32 · 1 GiB"
                    } else {
                        "  BIOS · GRUB · 1 MiB"
                    }
                    .into(),
                );
                if let Ok((sizes, free)) = s.resolve(d.size, *efi, l) {
                    for (i, &mib) in sizes.iter().enumerate().filter(|(_, n)| **n != 0) {
                        if i == 3 {
                            lines.push(format!("  swap · {}", size(mib)));
                        } else {
                            lines.push(format!(
                                "  {} · {} · {}",
                                MOUNTS[i],
                                s.filesystem(i),
                                size(mib)
                            ));
                        }
                    }
                    if free != 0 {
                        lines.push(format!(
                            "  {} · {}",
                            l.t("Unallocated", "Свободно"),
                            size(free)
                        ));
                    }
                }
            }
            Self::Existing(plan) => {
                for (p, u) in plan.iter().filter(|(_, u)| *u != Use::SKIP) {
                    lines.push(format!(
                        "  {} · {} · {}",
                        path(&d.path, p.index),
                        size(p.bytes / MIB),
                        u.label(l)
                    ));
                }
            }
            _ => {}
        }
        lines.join("\n")
    }

    pub fn verify(&self, d: &Disk) -> Result<()> {
        if let Self::Existing(plan) = self {
            let current = partitions(d, false)?;
            if plan
                .iter()
                .any(|(p, u)| *u != Use::SKIP && !current.contains(p))
            {
                return Err("Partition changed or in use. Select the disk again.".into());
            }
        }
        Ok(())
    }

    pub fn encode(&self, d: Option<&Disk>) -> Result<String> {
        match self {
            Self::Split(s, efi) => {
                let (sizes, _) = s.resolve(d.ok_or("Missing disk")?.size, *efi, Lang::En)?;
                Ok(sizes
                    .into_iter()
                    .enumerate()
                    .filter(|(_, mib)| *mib != 0)
                    .map(|(i, mib)| format!("{}:{}:{mib}", NAMES[i], s.filesystem(i)))
                    .collect::<Vec<_>>()
                    .join(","))
            }
            Self::Existing(plan) => Ok(plan
                .iter()
                .filter(|(_, u)| *u != Use::SKIP)
                .map(|(p, u)| format!("{}:{}:{}:{}:{}", u.0, u.1, p.index, p.uuid, p.bytes))
                .collect::<Vec<_>>()
                .join(",")),
            _ => Ok(String::new()),
        }
    }
}

pub fn choose(
    ui: &mut Ui,
    d: &Disk,
    efi: bool,
    dry: bool,
    previous: Option<&Layout>,
) -> Result<std::result::Result<Layout, Nav>> {
    let l = ui.lang;
    let mut modes=vec![
        Choice{label:l.t("Use entire disk","Весь диск"), detail:l.t("Replace all partitions. Create a system partition with optional encryption on UEFI.","Заменить все разделы. Для UEFI доступно шифрование системного раздела."),preview:""},
        Choice{label:l.t("Partition sizes","Разделить диск"),detail:l.t("Replace the table with a new GPT. Set sizes for /, /home, /nix and swap. No encryption.","Заменить таблицу новой GPT. Задать размеры /, /home, /nix и swap. Без шифрования."),preview:""},
    ];
    if efi {
        modes.push(Choice{label:l.t("Use existing partitions","Существующие разделы"),detail:l.t("Assign mount points on a GPT disk. Keep the EFI partition and optionally the contents of /home.","Назначить точки монтирования на GPT. Сохранить раздел EFI и при желании данные /home."),preview:""});
    }
    let mut at = match previous {
        Some(Layout::Split(..)) => 1,
        Some(Layout::Existing(_)) if efi => 2,
        _ => 0,
    };
    loop {
        at = match ui.menu(l.t("Disk layout", "Разметка диска"), &d.label(), &modes, at)?
        {
            Ok(i) => i,
            Err(nav) => return Ok(Err(nav)),
        };
        let result = match at {
            0 => return Ok(Ok(Layout::Whole)),
            1 => {
                let split = match previous {
                    Some(Layout::Split(s, _)) => *s,
                    _ => Split::default(),
                };
                split.edit(ui, d, efi)?.map(|s| Layout::Split(s, efi))
            }
            _ => {
                let old = match previous {
                    Some(Layout::Existing(plan)) => Some(plan),
                    _ => None,
                };
                match assign(ui, d, dry, old) {
                    Ok(result) => result.map(Layout::Existing),
                    Err(error) => {
                        ui.info(
                            l.t("Could not read partitions", "Не удалось прочитать разделы"),
                            &error.to_string(),
                        )?;
                        continue;
                    }
                }
            }
        };
        if !matches!(result, Err(Nav::Back)) {
            return Ok(result);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Amount::{Fill, Fixed};

    #[test]
    fn editor_accepts_units_and_rejects_overflow() {
        for (text, value) in [
            ("", Fixed(0)),
            (" * ", Fill),
            ("32", Fixed(32768)),
            ("512m", Fixed(512)),
            ("2 GiB", Fixed(2048)),
            ("1T", Fixed(1048576)),
        ] {
            assert_eq!(Amount::parse(text), Some(value));
            assert_eq!(Amount::parse(&value.input()), Some(value));
        }
        for text in [
            "1.5",
            "-1",
            "12K",
            "+5",
            "MiB",
            "18446744073709551615G",
            "8:extra",
        ] {
            assert_eq!(Amount::parse(text), None);
        }
    }

    #[test]
    fn resolves_only_one_remainder_and_reserves_boot_and_gpt() {
        let mut s = Split::default();
        let capacity = 8192 * MIB + 512;
        s.sizes = [Fill, Fixed(1024), Fixed(1024), Fixed(510)];
        assert_eq!(
            s.resolve(capacity, true, Lang::En),
            Ok(([4608, 1024, 1024, 510], 0))
        );
        assert_eq!(
            s.resolve(capacity, false, Lang::En),
            Ok(([5631, 1024, 1024, 510], 0))
        );
        s.sizes[0] = Fixed(4096);
        assert_eq!(s.resolve(capacity, true, Lang::En).unwrap().1, 512);
        for bad in [
            [Fill, Fill, Fixed(0), Fixed(0)],
            [Fixed(0); 4],
            [Fill, Fixed(1), Fixed(0), Fixed(0)],
            [Fill, Fixed(u64::MAX), Fixed(0), Fixed(0)],
            [Fixed(7166), Fill, Fixed(0), Fixed(0)],
        ] {
            s.sizes = bad;
            assert!(s.resolve(capacity, true, Lang::Ru).is_err());
        }
        s.sizes = [Fill, Fixed(64), Fixed(0), Fixed(0)];
        s.fs[1] = 1;
        assert!(s.resolve(capacity, true, Lang::Ru).is_err());
    }

    #[test]
    fn only_direct_idle_gpt_children_can_be_assigned() {
        let row = serde_json::json!({"partn":1, "type":"part", "name":"/dev/nvme0n1p1",
            "size":1073741824u64, "fstype":"vfat", "parttype":ESP.to_uppercase(),
            "partuuid":"12345678-ABCD-4123-a456-000000000001", "ro":false,"mountpoints":[null]});
        let mut table = serde_json::json!({"blockdevices":[{"type":"disk", "name":"/dev/nvme0n1","pttype":"gpt", "children":[row]}]});
        let read = |data: &Value| parse(&data.to_string(), "/dev/nvme0n1").unwrap();
        let parts = read(&table);
        assert_eq!(actions(&parts[0]), vec![Use::SKIP, Use("boot", "keep")]);
        assert_eq!(
            Layout::Existing(vec![(parts[0].clone(), Use("boot", "keep"))])
                .encode(None)
                .unwrap(),
            "boot:keep:1:12345678-abcd-4123-a456-000000000001:1073741824"
        );
        for (key, value) in [
            ("ro", serde_json::json!(true)),
            ("mountpoints", serde_json::json!(["/mnt"])),
            ("children", serde_json::json!([{"type":"crypt"}])),
        ] {
            let mut used = table.clone();
            used["blockdevices"][0]["children"][0][key] = value;
            assert_eq!(actions(&read(&used)[0]), vec![Use::SKIP]);
        }
        table["blockdevices"][0]["children"][0]["name"] = serde_json::json!("/dev/vda1");
        assert!(read(&table).is_empty());
    }
}
