use std::{
    collections::VecDeque,
    ffi::{CStr, c_char, c_int, c_void},
    fs::File,
    io::{BufRead, BufReader, Write},
    path::PathBuf,
    process::{Child, Command, Stdio},
    ptr, slice,
    sync::mpsc::{self, Receiver, SyncSender},
    thread,
    time::{Duration, Instant},
};

use crossterm::event::{self, KeyCode};
use ratatui::{
    layout::{Constraint, Layout},
    style::{Color, Style},
    widgets::{Paragraph, Wrap},
};
use zeroize::{Zeroize, Zeroizing};

use crate::ui::{Choice, Nav, Result, Ui, section};

pub const STABLE: &str = match option_env!("NIXITH_STABLE") {
    Some(release) => release,
    None => "26.11 Zokor (stable)",
};
pub const UNSTABLE: &str = match option_env!("NIXITH_UNSTABLE") {
    Some(release) => release,
    None => "27.05 (unstable)",
};

pub fn hash(secret: &str, dry: bool, musl: bool) -> Result<String> {
    if dry {
        return Ok("!".into());
    }
    let mut input = Zeroizing::new(secret.as_bytes().to_vec());
    input.push(0);
    let mut salt = [0 as c_char; 192]; // CRYPT_GENSALT_OUTPUT_SIZE
    // libxcrypt supplies random bytes when the random input pointer is null.
    let setting = unsafe {
        crypt_gensalt_rn(
            (if musl { c"$6$" } else { c"$y$" }).as_ptr(),
            0,
            ptr::null(),
            0,
            salt.as_mut_ptr(),
            salt.len() as c_int,
        )
    };
    if setting.is_null() {
        return Err("Could not generate a password salt.".into());
    }
    let mut buffer = ptr::null_mut();
    let mut size = 0;
    // crypt_ra allocates storage for the returned NUL-terminated hash and its working state.
    let hashed = unsafe { crypt_ra(input.as_ptr().cast(), setting, &mut buffer, &mut size) };
    let result = if hashed.is_null() {
        Err("Could not hash the account password.".into())
    } else {
        // Copy the result before freeing libxcrypt's storage.
        unsafe { CStr::from_ptr(hashed) }
            .to_str()
            .map(str::to_owned)
            .map_err(Into::into)
    };
    if !buffer.is_null() {
        // The size is set by crypt_ra. Clear the work buffer before returning it to libc.
        unsafe {
            slice::from_raw_parts_mut(buffer.cast::<u8>(), size as usize).zeroize();
            free(buffer);
        }
    }
    result
}

#[link(name = "crypt")]
unsafe extern "C" {
    fn crypt_gensalt_rn(
        prefix: *const c_char,
        count: std::ffi::c_ulong,
        random: *const c_char,
        random_size: c_int,
        output: *mut c_char,
        output_size: c_int,
    ) -> *mut c_char;
    fn crypt_ra(
        password: *const c_char,
        setting: *const c_char,
        data: *mut *mut c_void,
        size: *mut c_int,
    ) -> *mut c_char;
    fn free(buffer: *mut c_void);
}

#[cfg(test)]
mod tests {
    use super::hash;

    #[test]
    fn account_hashes_use_yescrypt_with_independent_salts() {
        assert!(
            hash("test password", false, true)
                .unwrap()
                .starts_with("$6$")
        );
        let first = hash("test password", false, false).unwrap();
        let second = hash("test password", false, false).unwrap();
        assert!(first.starts_with("$y$") && second.starts_with("$y$"));
        assert_ne!(first, second);
        assert_eq!(hash("test password", true, false).unwrap(), "!");
    }
}

pub type Settings = Vec<(&'static str, String)>;

struct Install {
    child: Child,
    messages: Receiver<Message>,
    log: PathBuf,
}

enum Message {
    Line(String),
    ReadError(String),
}

impl Install {
    fn start(settings: &Settings, mut key: Zeroizing<String>, dry: bool) -> Result<Self> {
        let log_dir = if dry {
            std::env::temp_dir()
        } else {
            PathBuf::from("/run")
        };
        // mktemp atomically creates a private directory. The log remains available to the user on failure.
        let dir = Command::new("mktemp")
            .args(["-d", "-p"])
            .arg(&log_dir)
            .arg("nixith-install.XXXXXXXX")
            .output()?;
        if !dir.status.success() {
            return Err("Could not create a private installation log directory.".into());
        }
        let log = PathBuf::from(String::from_utf8(dir.stdout)?.trim()).join("install.log");
        let file = File::create(&log)?;

        let (reader, writer) = rustix::pipe::pipe_with(rustix::pipe::PipeFlags::CLOEXEC)?;
        let writer = File::from(writer);
        let script = if dry {
            std::env::var_os("NIXITH_INSTALL_SH")
        } else {
            None
        };
        let script = script.unwrap_or_else(|| {
            option_env!("NIXITH_INSTALL_SH")
                .unwrap_or("./install.sh")
                .into()
        });
        let pins = option_env!("NIXITH_PINS").unwrap_or("../../lib");
        let encrypted = !key.is_empty() && !dry;
        let mut command = Command::new("bash");
        // Hidden options must not leak in from a shell or a previous plan.
        for (key, _) in std::env::vars_os() {
            if key.as_encoded_bytes().starts_with(b"NI_") {
                command.env_remove(key);
            }
        }
        command
            .arg(script)
            .envs(settings.iter().map(|(k, v)| (k, v)))
            .env("NI_PINS", pins)
            .env("NI_DRY", flag(dry))
            .env_remove("NI_LUKS_FD")
            .stdin(if encrypted {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::from(writer.try_clone()?))
            .stderr(Stdio::from(writer));
        if encrypted {
            command.env("NI_LUKS_FD", "0");
        }
        let mut child = command.spawn()?;
        drop(command);
        let (tx, messages) = mpsc::sync_channel(256);
        thread::spawn(move || consume(File::from(reader), file, tx));
        if let Some(mut input) = child.stdin.take()
            && let Err(error) = writeln!(input, "{}", key.as_str())
        {
            drop(input);
            for _ in messages {}
            let _ = child.wait();
            return Err(error.into());
        }
        key.zeroize();
        Ok(Self {
            child,
            messages,
            log,
        })
    }
}

fn consume(reader: File, mut log: File, sender: SyncSender<Message>) {
    let chunks = BufReader::new(reader).split(b'\n');
    for line in chunks {
        match line {
            Ok(line) => {
                let _ = log.write_all(&line).and_then(|_| log.write_all(b"\n"));
                let text = String::from_utf8_lossy(&line)
                    .chars()
                    .filter(|c| !c.is_control())
                    .collect();
                // Continue logging and draining the installer if the terminal has disconnected.
                let _ = sender.send(Message::Line(text));
            }
            Err(error) => {
                let _ = sender.send(Message::ReadError(error.to_string()));
                break;
            }
        }
    }
}

pub fn flag(value: bool) -> &'static str {
    if value { "1" } else { "0" }
}

const STAGES: &[(&str, &str)] = &[
    ("Preparing the disk", "Подготовка диска"),
    ("Creating file systems", "Файловые системы"),
    ("Writing the configuration", "Запись конфигурации"),
    ("Installing NixithOS", "Установка NixithOS"),
    ("Finishing", "Завершение"),
];

const TIPS: &[(&str, &str)] = &[
    (
        "Use nixith manual to open the offline NixithOS handbook.",
        "Команда nixith manual открывает офлайн-руководство NixithOS.",
    ),
    (
        "Edit /etc/nixith/configuration.nix and run sudo nixith switch to apply changes.",
        "Измените /etc/nixith/configuration.nix и примените настройки командой sudo nixith switch.",
    ),
    (
        "Use nixith services and nixith why UNIT to inspect services and their logs.",
        "Смотрите службы и их журналы через nixith services и nixith why UNIT.",
    ),
    (
        "The boot menu lets you start a previous generation if a change fails.",
        "Если после обновления система не загружается, выберите предыдущее поколение в загрузочном меню.",
    ),
];

const MUSL_TIPS: &[(&str, &str)] = &[
    (
        "Log in on tty1 or on the serial console at 115200 baud. The keyboard layout is US.",
        "Вход доступен на tty1 и через последовательный порт на скорости 115200 бод. Раскладка US.",
    ),
    (
        "Use nixith services to see dinit services and nixith status NAME to check one.",
        "Список служб dinit открывает nixith services. Для проверки службы выполните nixith status ИМЯ.",
    ),
];

pub enum Outcome {
    Back,
    Exit,
    Reboot,
}

pub fn install(
    ui: &mut Ui,
    settings: &Settings,
    key: Zeroizing<String>,
    dry: bool,
) -> Result<Outcome> {
    let mut install = Install::start(settings, key, dry)?;
    let musl = settings
        .iter()
        .any(|(key, value)| *key == "NI_USERSPACE" && value == "musl");
    let result = progress(ui, &mut install, if musl { MUSL_TIPS } else { TIPS });
    if result.is_err() {
        // Keep draining before waiting so a broken terminal cannot stall the child on a full pipe.
        for _ in install.messages {}
        let _ = install.child.wait();
    }
    let error = result?;
    let l = ui.lang;
    let failed = error.is_some();
    let (title, text, buttons) = match error {
        Some(error) => (
            l.t("The installation failed", "Установка не удалась"),
            format!(
                "{error}\n{} {}",
                l.t("Log:", "Журнал:"),
                install.log.display()
            ),
            [
                l.t("Back", "Назад"),
                l.t("Shell", "Консоль"),
                l.t("Exit", "Выход"),
            ],
        ),
        None => (
            l.t("Done", "Готово"),
            if dry {
                format!(
                    "{} {}",
                    l.t("The installation plan is in", "План установки записан в"),
                    install.log.display()
                )
            } else {
                l.t("NixithOS is installed. Remove the installation medium before booting the new system.",
                    "NixithOS установлена. Извлеките установочный носитель перед загрузкой новой системы.").into()
            },
            [
                if dry {
                    l.t("Show plan", "Показать план")
                } else {
                    l.t("Restart", "Перезагрузить")
                },
                l.t("Shell", "Консоль"),
                l.t("Exit", "Выход"),
            ],
        ),
    };
    let items = buttons.map(Choice::from);
    loop {
        break match ui.menu(title, &text, &items, if dry && !failed { 2 } else { 0 })? {
            Ok(0) if failed => Ok(Outcome::Back),
            Ok(0) if dry => {
                ui.external(Command::new("less").arg(&install.log))?;
                continue;
            }
            Ok(0) => Ok(Outcome::Reboot),
            Ok(1) => {
                ui.shell()?;
                continue;
            }
            Err(Nav::Back) if failed => Ok(Outcome::Back),
            _ => Ok(Outcome::Exit),
        };
    }
}

fn progress(ui: &mut Ui, install: &mut Install, tips: &[(&str, &str)]) -> Result<Option<String>> {
    let l = ui.lang;
    let mut tail = VecDeque::new();
    let mut stage = 0;
    let mut done = false;
    let mut error = None;
    let start = Instant::now();
    let mut tip_at = start;
    let mut tip = 0;
    let mut show_log = false;
    let mut scroll = 0_usize;

    loop {
        let mut ended = false;
        for _ in 0..256 {
            let item = match install.messages.try_recv() {
                Ok(line) => line,
                Err(mpsc::TryRecvError::Disconnected) => {
                    ended = true;
                    break;
                }
                Err(mpsc::TryRecvError::Empty) => break,
            };
            let line = match item {
                Message::ReadError(message) => {
                    error = Some(message);
                    continue;
                }
                Message::Line(line) => line,
            };
            if let Some(step) = line.strip_prefix("::step ") {
                if let Some(index) = step
                    .split_whitespace()
                    .next()
                    .and_then(|n| n.parse::<usize>().ok())
                {
                    stage = index.min(STAGES.len());
                }
            } else if line == "::done" {
                done = true;
            } else if let Some(message) = line.strip_prefix("::fail ") {
                error = Some(message.to_owned());
            } else {
                tail.push_back(line);
                if tail.len() > 400 {
                    tail.pop_front();
                }
            }
        }
        if ended {
            let status = install.child.wait()?;
            if !status.success() || !done {
                error.get_or_insert_with(|| {
                    format!(
                        "{} ({status})",
                        l.t("Installation stopped", "Установка прервалась")
                    )
                });
            }
            return Ok(error);
        }

        if tip_at.elapsed() >= Duration::from_secs(11) {
            tip = (tip + 1) % tips.len();
            tip_at = Instant::now();
        }
        let seconds = start.elapsed().as_secs();
        let title = format!(
            "{}  {:02}:{:02}",
            l.t("Installing NixithOS", "Установка NixithOS"),
            seconds / 60,
            seconds % 60
        );
        ui.draw(
            l.t(
                "Tab Log   ↑↓ Scroll   ←→ Tips",
                "Tab Журнал   ↑↓ Прокрутка   ←→ Советы",
            ),
            |frame, area| {
                let body = section(frame, area, &title, "");
                let [steps, advice, log] = Layout::vertical([
                    Constraint::Length(STAGES.len() as u16 + 1),
                    Constraint::Length(if show_log || body.height < 13 { 0 } else { 4 }),
                    Constraint::Min(0),
                ])
                .areas(body);
                let lines = STAGES
                    .iter()
                    .enumerate()
                    .map(|(index, &(en, ru))| {
                        let mark = if index + 1 < stage {
                            "✓"
                        } else if index + 1 == stage {
                            "›"
                        } else {
                            " "
                        };
                        format!("{mark} {}", l.t(en, ru))
                    })
                    .collect::<Vec<_>>()
                    .join("\n");
                frame.render_widget(Paragraph::new(lines), steps);
                frame.render_widget(
                    Paragraph::new(l.t(tips[tip].0, tips[tip].1))
                        .style(Style::new().fg(Color::Cyan))
                        .wrap(Wrap { trim: true }),
                    advice,
                );
                let end = tail.len().saturating_sub(scroll);
                let lines = tail
                    .range(end.saturating_sub(log.height.into())..end)
                    .map(String::as_str)
                    .collect::<Vec<_>>()
                    .join("\n");
                frame.render_widget(Paragraph::new(lines), log);
            },
        )?;
        if event::poll(Duration::from_millis(100))? {
            match Ui::key()?.code {
                KeyCode::Tab | KeyCode::Char('l') => {
                    show_log = !show_log;
                    scroll = 0;
                }
                KeyCode::Up => {
                    show_log = true;
                    scroll = (scroll + 1).min(tail.len().saturating_sub(1));
                }
                KeyCode::Down => scroll = scroll.saturating_sub(1),
                KeyCode::Left => {
                    tip = (tip + tips.len() - 1) % tips.len();
                    tip_at = Instant::now();
                }
                KeyCode::Right => {
                    tip = (tip + 1) % tips.len();
                    tip_at = Instant::now();
                }
                _ => {}
            }
        }
    }
}
