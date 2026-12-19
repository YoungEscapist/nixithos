mod backend;
mod navigation;
mod ui;

use backend::{
    Action, Backend, BuildMode, BuildPlan, Config, Generation, Service, ServiceDetail, Settings,
};
use crossterm::{
    cursor::{Hide, Show},
    event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers},
    execute,
    terminal::{EnterAlternateScreen, LeaveAlternateScreen, disable_raw_mode, enable_raw_mode},
};
use ratatui::{Terminal, backend::CrosstermBackend};
use std::{
    env,
    io::{self, IsTerminal, Write},
    sync::mpsc::{self, Receiver, Sender},
    thread,
    time::Duration,
};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Page {
    Doctor,
    Generations,
    Services,
    Delta,
    Store,
    Config,
    Manual,
}

const PAGES: [Page; 7] = [
    Page::Doctor,
    Page::Generations,
    Page::Services,
    Page::Delta,
    Page::Store,
    Page::Config,
    Page::Manual,
];

impl Page {
    fn label(self) -> &'static str {
        match self {
            Self::Doctor => "Doctor",
            Self::Generations => "Generations",
            Self::Services => "Services",
            Self::Delta => "Nix Delta",
            Self::Store => "Nix store",
            Self::Config => "Configuration",
            Self::Manual => "Handbook",
        }
    }
}

#[derive(Clone, Copy)]
enum Load {
    Page(Page),
    GarbagePreview,
}
struct Response {
    id: u64,
    load: Load,
    text: Result<String, String>,
}

#[derive(Clone, Copy)]
enum Input {
    Compare,
    ServiceFilter,
    Enable,
    Disable,
    Package,
    Only,
}
impl Input {
    fn prompt(self) -> &'static str {
        match self {
            Self::Compare => "Two generation numbers, oldest first (e.g. 77 78)",
            Self::ServiceFilter => "Filter by service name or description",
            Self::Enable => "Service option (e.g. openssh or printing)",
            Self::Disable => "Service option (e.g. openssh or printing)",
            Self::Package => "Nixpkgs package attribute (e.g. ripgrep or python3Packages.pip)",
            Self::Only => "Options separated by commas or spaces (e.g. services.openssh)",
        }
    }
    fn title(self) -> &'static str {
        match self {
            Self::Compare => "Compare generations",
            Self::ServiceFilter => "Filter services",
            Self::Enable => "Enable a service",
            Self::Disable => "Disable a service",
            Self::Package => "Add an application",
            Self::Only => "Partial rebuild",
        }
    }
}

enum Popup {
    Confirm(Action),
    Input(Input, String),
    Text {
        title: String,
        text: String,
        scroll: u16,
    },
}

struct App {
    backend: Backend,
    page: Page,
    text: String,
    status: String,
    scroll: u16,
    selected: usize,
    generations: Vec<Generation>,
    services: Vec<Service>,
    filter: String,
    service_mode: usize,
    compare: Option<(u64, u64)>,
    config: Option<Config>,
    language: &'static str,
    popup: Option<Popup>,
    tx: Sender<Response>,
    rx: Receiver<Response>,
    request: u64,
    busy: bool,
}

impl App {
    fn new(backend: Backend) -> Self {
        let (tx, rx) = mpsc::channel();
        let locale = env::var("LC_ALL")
            .ok()
            .filter(|s| !s.is_empty())
            .or_else(|| env::var("LC_MESSAGES").ok().filter(|s| !s.is_empty()))
            .or_else(|| env::var("LANG").ok())
            .unwrap_or_default();
        let mut app = Self {
            backend,
            page: Page::Doctor,
            text: String::new(),
            status: String::new(),
            scroll: 0,
            selected: 0,
            generations: Vec::new(),
            services: Vec::new(),
            filter: String::new(),
            service_mode: 0,
            compare: None,
            config: None,
            language: if locale.starts_with("ru") { "ru" } else { "en" },
            popup: None,
            tx,
            rx,
            request: 0,
            busy: false,
        };
        app.load(Load::Page(Page::Doctor));
        app
    }

    fn load(&mut self, load: Load) {
        self.request += 1;
        self.busy = true;
        self.scroll = 0;
        let id = self.request;
        let tx = self.tx.clone();
        let backend = self.backend.clone();
        let compare = self.compare;
        let language = self.language;
        thread::spawn(move || {
            let text = match load {
                Load::Page(Page::Doctor) => backend.report(&["health"]),
                Load::Page(Page::Generations) => backend.report(&["generations"]),
                Load::Page(Page::Services) => backend.services(),
                Load::Page(Page::Delta) => match compare {
                    Some((from, to)) => {
                        backend.report(&["compare", &from.to_string(), &to.to_string()])
                    }
                    None => backend.report(&["compare"]),
                },
                Load::Page(Page::Store) => backend.report(&["maintenance"]),
                Load::Page(Page::Config) => backend.report(&["settings"]),
                Load::Page(Page::Manual) => backend.report(&["manual", language]),
                Load::GarbagePreview => backend.report(&["garbage-preview"]),
            };
            let _ = tx.send(Response { id, load, text });
        });
    }

    fn receive(&mut self) {
        while let Ok(response) = self.rx.try_recv() {
            if response.id != self.request {
                continue;
            }
            self.busy = false;
            let Ok(text) = response.text else {
                self.popup = Some(Popup::Text {
                    title: "Unable to read data".into(),
                    text: response.text.unwrap_err(),
                    scroll: 0,
                });
                continue;
            };
            match response.load {
                Load::Page(Page::Generations) => {
                    let selected = self
                        .generations
                        .get(self.selected)
                        .map(|generation| generation.number);
                    self.generations = text.lines().filter_map(Generation::from_row).collect();
                    self.selected = selected
                        .and_then(|number| self.generations.iter().position(|g| g.number == number))
                        .unwrap_or(0);
                }
                Load::Page(Page::Services) => {
                    self.services = text.lines().filter_map(Service::from_row).collect();
                    self.selected = self
                        .selected
                        .min(self.filtered_services().len().saturating_sub(1));
                }
                Load::Page(Page::Config) => match serde_json::from_str::<Config>(&text) {
                    Ok(config) => {
                        self.config = Some(config);
                        self.selected = self
                            .selected
                            .min(self.config_entries().len().saturating_sub(1));
                    }
                    Err(error) => {
                        self.status = format!("Cannot read configuration settings: {error}")
                    }
                },
                _ => self.text = text,
            }
        }
    }

    fn select_page(&mut self, page: Page) {
        if self.page == page {
            return;
        }
        self.page = page;
        self.selected = 0;
        self.scroll = 0;
        self.status.clear();
        self.text.clear();
        self.load(Load::Page(page));
    }

    fn filtered_services(&self) -> Vec<&Service> {
        const STATES: [&str; 4] = ["failed", "", "active", "inactive"];
        let filter = self.filter.to_lowercase();
        self.services
            .iter()
            .filter(|service| {
                (self.service_mode == 1 || service.state == STATES[self.service_mode])
                    && (filter.is_empty()
                        || service.name.to_lowercase().contains(&filter)
                        || service.description.to_lowercase().contains(&filter))
            })
            .collect()
    }

    fn config_entries(&self) -> Vec<(&str, Option<bool>)> {
        let Some(config) = &self.config else {
            return Vec::new();
        };
        config
            .settings
            .services
            .iter()
            .map(|(name, enabled)| (name.as_str(), Some(*enabled)))
            .chain(
                config
                    .settings
                    .packages
                    .iter()
                    .map(|name| (name.as_str(), None)),
            )
            .collect()
    }

    fn move_cursor(&mut self, distance: isize) {
        let length = match self.page {
            Page::Generations => self.generations.len(),
            Page::Services => self.filtered_services().len(),
            Page::Config => self.config_entries().len(),
            _ => {
                self.scroll = scroll_text(self.scroll, distance, &self.text);
                return;
            }
        };
        self.selected = self
            .selected
            .saturating_add_signed(distance)
            .min(length.saturating_sub(1));
    }

    fn confirm(&mut self, action: Action) {
        self.popup = Some(Popup::Confirm(action));
    }
    fn input(&mut self, kind: Input) {
        self.popup = Some(Popup::Input(kind, String::new()));
    }

    fn accept_input(&mut self, kind: Input, text: String) {
        let value = text.trim();
        match kind {
            Input::Compare => {
                let numbers: Vec<_> = value.split_whitespace().map(str::parse::<u64>).collect();
                match numbers.as_slice() {
                    [] => self.compare = None,
                    [Ok(from), Ok(to)] => self.compare = Some((*from, *to)),
                    _ => {
                        self.status = "Enter two generation numbers.".into();
                        return;
                    }
                }
                self.load(Load::Page(Page::Delta));
            }
            Input::ServiceFilter => {
                self.filter = value.into();
                self.selected = 0;
            }
            Input::Only => {
                let only: Vec<_> = value
                    .split(|c: char| c == ',' || c.is_whitespace())
                    .filter(|part| !part.is_empty())
                    .map(str::to_owned)
                    .collect();
                if only.is_empty() || only.iter().any(|name| !valid_attribute(name)) {
                    self.status = "Enter one or more Nix option paths.".into();
                    return;
                }
                self.confirm_build(BuildMode::Switch, only);
            }
            Input::Package | Input::Enable | Input::Disable => {
                if !valid_attribute(value) {
                    self.status = "Enter a Nix attribute name, such as openssh or ripgrep.".into();
                    return;
                }
                let Some(config) = &self.config else {
                    return;
                };
                let mut settings = config.settings.clone();
                if matches!(kind, Input::Package) {
                    settings.packages.insert(value.into());
                    self.confirm_change(
                        settings,
                        format!("Install {value}"),
                        "environment.systemPackages".into(),
                    );
                } else {
                    let enabled = matches!(kind, Input::Enable);
                    settings.services.insert(value.into(), enabled);
                    let verb = if enabled { "Enable" } else { "Disable" };
                    self.confirm_change(
                        settings,
                        format!("{verb} {value}"),
                        format!("services.{value}.enable"),
                    );
                }
            }
        }
    }

    fn confirm_build(&mut self, mode: BuildMode, only: Vec<String>) {
        if let Some(config) = &self.config {
            self.confirm(Action::Build(
                BuildPlan { mode, only },
                config.configuration.clone(),
                config.flake,
            ));
        }
    }

    fn confirm_change(&mut self, settings: Settings, label: String, option: String) {
        let Some(config) = &self.config else {
            return;
        };
        match serde_json::to_string(&settings) {
            Ok(settings) => {
                let partial = std::path::Path::new("/run/current-system/nixith/source.json")
                    .is_file()
                    .then_some(option);
                self.confirm(Action::Change {
                    plan: BuildPlan {
                        mode: BuildMode::Switch,
                        only: partial.iter().cloned().collect(),
                    },
                    fingerprint: config.fingerprint.clone(),
                    settings,
                    label,
                    partial,
                });
            }
            Err(error) => self.status = error.to_string(),
        }
    }

    fn key(&mut self, key: KeyEvent) -> EventResult {
        if key.modifiers.contains(KeyModifiers::CONTROL) && key.code == KeyCode::Char('c') {
            if self.popup.is_some() {
                self.popup = None;
                return EventResult::Continue;
            }
            return EventResult::Quit;
        }
        let confirmed = navigation::confirm(
            matches!(self.popup, Some(Popup::Confirm(_))),
            matches!(key.code, KeyCode::Char('y' | 'Y')),
            key.kind == KeyEventKind::Press,
            key.modifiers.difference(KeyModifiers::SHIFT).is_empty(),
        );
        if let Some(popup) = self.popup.take() {
            match popup {
                Popup::Confirm(mut action) => match key.code {
                    _ if confirmed => return EventResult::Perform(action),
                    KeyCode::Esc | KeyCode::Enter | KeyCode::Char('n' | 'q') => {}
                    code => {
                        match code {
                            KeyCode::Char('m') => action.toggle_mode(),
                            KeyCode::Char('o') => action.toggle_scope(),
                            _ => {}
                        }
                        self.popup = Some(Popup::Confirm(action));
                    }
                },
                Popup::Input(kind, mut text) => match key.code {
                    KeyCode::Enter => self.accept_input(kind, text),
                    KeyCode::Esc => {}
                    code => {
                        if key.modifiers.contains(KeyModifiers::CONTROL)
                            && code == KeyCode::Char('u')
                        {
                            text.clear();
                        } else if let KeyCode::Backspace = code {
                            text.pop();
                        } else if let KeyCode::Char(ch) = code
                            && !ch.is_control()
                            && text.len() < 200
                        {
                            text.push(ch);
                        }
                        self.popup = Some(Popup::Input(kind, text));
                    }
                },
                Popup::Text {
                    title,
                    text,
                    mut scroll,
                } => match key.code {
                    KeyCode::Char('q') | KeyCode::Esc | KeyCode::Enter => {}
                    code => {
                        let delta = match code {
                            KeyCode::Up => -1,
                            KeyCode::Down => 1,
                            KeyCode::Home => -isize::MAX,
                            KeyCode::End => isize::MAX,
                            KeyCode::PageUp => -12,
                            KeyCode::PageDown => 12,
                            _ => 0,
                        };
                        scroll = scroll_text(scroll, delta, &text);
                        self.popup = Some(Popup::Text {
                            title,
                            text,
                            scroll,
                        });
                    }
                },
            }
            return EventResult::Continue;
        }

        match key.code {
            KeyCode::Char('q') | KeyCode::Esc => return EventResult::Quit,
            KeyCode::F(1) | KeyCode::Char('?') => self.select_page(Page::Manual),
            KeyCode::Char(ch @ '1'..='7') => self.select_page(PAGES[ch as usize - '1' as usize]),
            KeyCode::Tab | KeyCode::BackTab => {
                let index = PAGES
                    .iter()
                    .position(|page| *page == self.page)
                    .unwrap_or(0);
                let next = navigation::next_page(index, PAGES.len(), key.code == KeyCode::Tab);
                self.select_page(PAGES[next]);
            }
            KeyCode::Up | KeyCode::Char('k') => self.move_cursor(-1),
            KeyCode::Down | KeyCode::Char('j') => self.move_cursor(1),
            KeyCode::PageUp => self.move_cursor(-12),
            KeyCode::PageDown => self.move_cursor(12),
            KeyCode::Home => self.move_cursor(-isize::MAX),
            KeyCode::End => self.move_cursor(isize::MAX),
            KeyCode::Char('r') if self.page != Page::Services => {
                self.load(Load::Page(self.page));
            }
            code => self.page_key(code),
        }
        EventResult::Continue
    }

    fn page_key(&mut self, code: KeyCode) {
        match self.page {
            Page::Generations => {
                if let Some(generation) = self.generations.get(self.selected).cloned() {
                    let mode = match code {
                        KeyCode::Char('t') => "test",
                        KeyCode::Char('b') => "boot",
                        KeyCode::Char('s') => "switch",
                        KeyCode::Char('x') if generation.flags.is_empty() => "delete",
                        KeyCode::Char('x') => {
                            self.status =
                                "The selected, active and booted generations are protected.".into();
                            return;
                        }
                        _ => return,
                    };
                    self.confirm(Action::Generation(mode, generation));
                }
            }
            Page::Services => match code {
                KeyCode::Char('/') => self.input(Input::ServiceFilter),
                KeyCode::Char('f') => {
                    self.service_mode = (self.service_mode + 1) % 4;
                    self.selected = 0;
                }
                KeyCode::Char('R') => self.load(Load::Page(Page::Services)),
                code => {
                    if let Some(service) = self.filtered_services().get(self.selected) {
                        let name = service.name.clone();
                        match code {
                            KeyCode::Enter | KeyCode::Char('w' | 'g' | 'G') => {
                                let detail = match code {
                                    KeyCode::Char('w') => ServiceDetail::Why,
                                    KeyCode::Char('g') => ServiceDetail::Graph,
                                    KeyCode::Char('G') => ServiceDetail::Dependents,
                                    _ => ServiceDetail::Logs,
                                };
                                let text = self.backend.service_detail(&name, detail);
                                self.popup = Some(Popup::Text {
                                    title: name,
                                    text,
                                    scroll: 0,
                                });
                            }
                            KeyCode::Char('s') => self.confirm(Action::Service("start", name)),
                            KeyCode::Char('x') => self.confirm(Action::Service("stop", name)),
                            KeyCode::Char('r') => self.confirm(Action::Service("restart", name)),
                            _ => {}
                        }
                    }
                }
            },
            Page::Delta if code == KeyCode::Char('c') => self.input(Input::Compare),
            Page::Store => match code {
                KeyCode::Char('p') => self.load(Load::GarbagePreview),
                KeyCode::Char('g') => self.confirm(Action::GarbageCollect),
                _ => {}
            },
            Page::Config => self.config_key(code),
            Page::Manual if code == KeyCode::Char('l') => {
                self.language = if self.language == "ru" { "en" } else { "ru" };
                self.load(Load::Page(Page::Manual));
            }
            _ => {}
        }
    }

    fn config_key(&mut self, code: KeyCode) {
        if self.busy {
            return;
        }
        let Some(config) = &self.config else {
            return;
        };
        match code {
            KeyCode::Char('e') => self.confirm(Action::Edit(config.configuration.clone())),
            KeyCode::Char('f' | 'v' | 't' | 'b') => {
                let mode = match code {
                    KeyCode::Char('f') => BuildMode::Switch,
                    KeyCode::Char('t') => BuildMode::Test,
                    KeyCode::Char('b') => BuildMode::Boot,
                    _ => BuildMode::Check,
                };
                self.confirm_build(mode, Vec::new());
            }
            KeyCode::Char('o') => self.input(Input::Only),
            _ if !config.supported => {
                self.status = "The quick editor needs the default file-based configuration.".into()
            }
            KeyCode::Char('s') => self.input(Input::Enable),
            KeyCode::Char('d') => self.input(Input::Disable),
            KeyCode::Char('a') => self.input(Input::Package),
            KeyCode::Char('x') | KeyCode::Enter => {
                if let Some((name, enabled)) = self.config_entries().get(self.selected).copied() {
                    let name = name.to_owned();
                    let mut settings = config.settings.clone();
                    match (enabled, code) {
                        (Some(enabled), KeyCode::Enter) => {
                            settings.services.insert(name.clone(), !enabled);
                            let verb = if enabled { "Disable" } else { "Enable" };
                            self.confirm_change(
                                settings,
                                format!("{verb} {name}"),
                                format!("services.{name}.enable"),
                            );
                        }
                        (Some(_), _) => {
                            settings.services.remove(&name);
                            self.confirm_change(
                                settings,
                                format!("Remove override for {name}"),
                                format!("services.{name}.enable"),
                            );
                        }
                        (None, KeyCode::Char('x')) => {
                            settings.packages.remove(&name);
                            self.confirm_change(
                                settings,
                                format!("Remove {name}"),
                                "environment.systemPackages".into(),
                            );
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }
}

fn valid_attribute(value: &str) -> bool {
    value.len() <= 160
        && value.split('.').all(|segment| {
            !segment.is_empty()
                && segment
                    .bytes()
                    .all(|ch| ch.is_ascii_alphanumeric() || b"_+-".contains(&ch))
        })
}

enum EventResult {
    Continue,
    Quit,
    Perform(Action),
}

fn scroll_text(scroll: u16, distance: isize, text: &str) -> u16 {
    usize::from(scroll)
        .saturating_add_signed(distance)
        .min(text.lines().count().saturating_sub(1))
        .min(usize::from(u16::MAX)) as u16
}

struct Session {
    terminal: Terminal<CrosstermBackend<io::Stdout>>,
    active: bool,
}
impl Session {
    fn new() -> io::Result<Self> {
        let mut session = Self {
            terminal: Terminal::new(CrosstermBackend::new(io::stdout()))?,
            active: false,
        };
        session.resume()?;
        Ok(session)
    }
    fn resume(&mut self) -> io::Result<()> {
        enable_raw_mode()?;
        self.active = true;
        execute!(self.terminal.backend_mut(), EnterAlternateScreen, Hide)?;
        self.terminal.clear()
    }
    fn suspend(&mut self) -> io::Result<()> {
        let raw = disable_raw_mode();
        let screen = execute!(self.terminal.backend_mut(), Show, LeaveAlternateScreen);
        self.active = false;
        raw.and(screen)
    }
}
impl Drop for Session {
    fn drop(&mut self) {
        if self.active {
            let _ = self.suspend();
        }
    }
}

fn run() -> io::Result<()> {
    match env::args().nth(1).as_deref() {
        Some("--help" | "-h") => {
            println!(
                "Usage: nixtui\nRun as root or launch with sudo for one authenticated session.\n1 Doctor · 2 Generations · 3 Services · 4 Nix Delta · 5 Nix store · 6 Configuration · 7 Handbook"
            );
            return Ok(());
        }
        Some(_) => return Err(io::Error::other("Usage: nixtui")),
        None => {}
    }
    if !io::stdin().is_terminal()
        || !io::stdout().is_terminal()
        || env::var("TERM").is_ok_and(|term| term == "dumb")
    {
        return Err(io::Error::other("nixtui needs an interactive terminal."));
    }
    let mut app = App::new(Backend::from_env()?);
    let mut session = Session::new()?;
    loop {
        app.receive();
        session.terminal.draw(|frame| ui::draw(frame, &app))?;
        if !event::poll(Duration::from_millis(100))? {
            continue;
        }
        let Event::Key(key) = event::read()? else {
            continue;
        };
        if !matches!(key.kind, KeyEventKind::Press | KeyEventKind::Repeat) {
            continue;
        }
        match app.key(key) {
            EventResult::Continue => {}
            EventResult::Quit => break,
            EventResult::Perform(action) => {
                session.suspend()?;
                println!("\nnixtui · {}\n", action.title());
                let outcome = app.backend.action_command(&action).status();
                app.status = match outcome {
                    Ok(result) if result.success() => "Action completed.".into(),
                    Ok(result) => format!("Action exited with {result}."),
                    Err(error) => format!("Could not start the action: {error}"),
                };
                println!("\n{} Press Enter to return.", app.status);
                io::stdout().flush()?;
                let _ = io::stdin().read_line(&mut String::new());
                app.load(Load::Page(app.page));
                session.resume()?;
            }
        }
    }
    Ok(())
}

fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("nixtui: {error}");
            std::process::ExitCode::FAILURE
        }
    }
}
