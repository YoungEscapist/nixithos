use std::io::{self, Stdout};
use std::path::Path;
use std::process::Command;

use crossterm::{
    event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers},
    execute, terminal,
};
use ratatui::{
    Frame, Terminal,
    backend::CrosstermBackend,
    layout::{Constraint, Direction, Layout, Rect},
    style::{Color, Modifier, Style},
    text::{Line, Text},
    widgets::{Block, Borders, List, ListItem, ListState, Paragraph, Wrap},
};
use zeroize::Zeroizing;

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Lang {
    En,
    Ru,
}

impl Lang {
    pub fn t<'a>(self, en: &'a str, ru: &'a str) -> &'a str {
        match self {
            Self::En => en,
            Self::Ru => ru,
        }
    }
}

pub struct Choice<'a> {
    pub label: &'a str,
    pub detail: &'a str,
    pub preview: &'a str,
}

impl<'a> From<&'a str> for Choice<'a> {
    fn from(label: &'a str) -> Self {
        Self {
            label,
            detail: "",
            preview: "",
        }
    }
}

#[derive(Clone, Copy)]
pub enum InputKind<'a> {
    Text,
    Secret,
    Options(&'a [&'a str]),
}

pub struct Field<'a> {
    label: &'a str,
    kind: InputKind<'a>,
    pub value: Zeroizing<String>,
    pub selected: usize,
}

impl<'a> Field<'a> {
    pub fn text(label: &'a str, value: &str) -> Self {
        Self {
            label,
            kind: InputKind::Text,
            value: Zeroizing::new(value.into()),
            selected: 0,
        }
    }

    pub fn secret(label: &'a str, value: &str) -> Self {
        Self {
            kind: InputKind::Secret,
            ..Self::text(label, value)
        }
    }

    pub fn options(label: &'a str, values: &'a [&'a str], selected: usize) -> Self {
        Self {
            kind: InputKind::Options(values),
            selected,
            ..Self::text(label, "")
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Nav {
    Back,
    Quit,
}

const ACCENT: Color = Color::Cyan;

enum Menu<'a> {
    Select,
    Search,
    Info,
    Checklist {
        checked: &'a mut [bool],
        sizes: &'a [usize],
    },
}

pub struct Ui {
    terminal: Terminal<CrosstermBackend<Stdout>>,
    pub lang: Lang,
    pub steps: &'static [(&'static str, &'static str)],
    pub step: usize,
    pub title: &'static str,
}

impl Ui {
    pub fn new(
        lang: Lang,
        steps: &'static [(&'static str, &'static str)],
        title: &'static str,
    ) -> Result<Self> {
        let terminal = Terminal::new(CrosstermBackend::new(io::stdout()))?;
        let mut ui = Self {
            terminal,
            lang,
            steps,
            step: 0,
            title,
        };
        ui.enter()?;
        Ok(ui)
    }

    fn enter(&mut self) -> Result<()> {
        terminal::enable_raw_mode()?;
        execute!(self.terminal.backend_mut(), terminal::EnterAlternateScreen)?;
        self.terminal.hide_cursor()?;
        self.terminal.clear()?;
        Ok(())
    }

    fn leave(&mut self) {
        let _ = self.terminal.show_cursor();
        let _ = execute!(self.terminal.backend_mut(), terminal::LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
    }

    pub fn external(&mut self, command: &mut Command) -> Result<()> {
        self.leave();
        let status = command.status();
        self.enter()?;
        status?;
        Ok(())
    }

    pub fn shell(&mut self) -> Result<()> {
        self.external(Command::new("bash").arg("-i"))
    }

    pub fn draw(&mut self, hint: &str, content: impl FnOnce(&mut Frame<'_>, Rect)) -> Result<()> {
        let (lang, steps, selected) = (self.lang, self.steps, self.step);
        let title = self.title;
        self.terminal.draw(|frame| {
            let outer = Block::default()
                .title(
                    Line::from(title).style(Style::new().fg(ACCENT).add_modifier(Modifier::BOLD)),
                )
                .borders(Borders::ALL);
            let area = outer.inner(frame.area());
            frame.render_widget(outer, frame.area());
            let [body, footer] =
                Layout::vertical([Constraint::Min(0), Constraint::Length(1)]).areas(area);
            frame.render_widget(Paragraph::new(hint).style(Style::new().fg(ACCENT)), footer);
            if body.width >= 86 && body.height >= steps.len() as u16 && !steps.is_empty() {
                let [sidebar, main] =
                    Layout::horizontal([Constraint::Length(23), Constraint::Min(0)]).areas(body);
                let items = steps.iter().enumerate().map(|(i, &(en, ru))| {
                    let style = if i == selected {
                        Style::new().fg(ACCENT).add_modifier(Modifier::BOLD)
                    } else {
                        Style::default()
                    };
                    ListItem::new(format!(
                        " {} {}",
                        if i == selected { "›" } else { " " },
                        lang.t(en, ru)
                    ))
                    .style(style)
                });
                frame.render_widget(
                    List::new(items).block(Block::default().borders(Borders::RIGHT)),
                    sidebar,
                );
                content(frame, main);
            } else {
                content(frame, body);
            }
        })?;
        Ok(())
    }

    pub fn key() -> Result<KeyEvent> {
        loop {
            match event::read()? {
                Event::Key(key) if key.kind != KeyEventKind::Release => return Ok(key),
                Event::Resize(..) => return Ok(KeyCode::Null.into()),
                _ => {}
            }
        }
    }

    fn navigate(&mut self, key: KeyEvent) -> Result<Option<Nav>> {
        match key.code {
            KeyCode::Esc => Ok(Some(Nav::Back)),
            KeyCode::F(10) | KeyCode::Char('c')
                if key.code == KeyCode::F(10) || key.modifiers.contains(KeyModifiers::CONTROL) =>
            {
                let l = self.lang;
                let buttons = [
                    Choice::from(l.t("Continue", "Продолжить")),
                    Choice::from(l.t("Exit to shell", "Выйти в консоль")),
                ];
                let selected =
                    self.menu_inner(l.t("Exit?", "Выйти?"), "", &buttons, 0, Menu::Info)?;
                Ok((selected == Ok(1)).then_some(Nav::Quit))
            }
            KeyCode::F(1) => {
                let l = self.lang;
                if let Err(error) =
                    self.external(Command::new("nixith").args(["manual", l.t("en", "ru")]))
                {
                    self.info(
                        l.t(
                            "Could not open the manual",
                            "Не удалось открыть руководство",
                        ),
                        &error.to_string(),
                    )?;
                }
                Ok(None)
            }
            KeyCode::F(2) => {
                self.shell()?;
                Ok(None)
            }
            _ => Ok(None),
        }
    }

    pub fn info(&mut self, title: &str, message: &str) -> Result<()> {
        let l = self.lang;
        let _ = self.menu_inner(
            title,
            message,
            &[Choice::from(l.t("OK", "ОК"))],
            0,
            Menu::Info,
        )?;
        Ok(())
    }

    pub fn review(&mut self, title: &str, text: &str) -> Result<std::result::Result<(), Nav>> {
        let l = self.lang;
        let mut scroll = 0u16;
        loop {
            self.draw(
                l.t(
                    "↑↓ Scroll   Enter Continue   Esc Back   F1 Manual   F10 Exit",
                    "↑↓ Прокрутка   Enter Далее   Esc Назад   F1 Справка   F10 Выход",
                ),
                |frame, area| {
                    let area = section(frame, area, title, "");
                    let content = Paragraph::new(text).wrap(Wrap { trim: false });
                    let lines = content.line_count(area.width) as u16;
                    scroll = scroll.min(lines.saturating_sub(area.height));
                    frame.render_widget(content.scroll((scroll, 0)), area);
                },
            )?;
            let key = Self::key()?;
            match key.code {
                KeyCode::Enter => return Ok(Ok(())),
                KeyCode::Up => scroll = scroll.saturating_sub(1),
                KeyCode::Down => scroll = scroll.saturating_add(1),
                KeyCode::PageUp => scroll = scroll.saturating_sub(8),
                KeyCode::PageDown => scroll = scroll.saturating_add(8),
                KeyCode::Home => scroll = 0,
                KeyCode::End => scroll = u16::MAX,
                _ => {
                    if let Some(nav) = self.navigate(key)? {
                        return Ok(Err(nav));
                    }
                }
            }
        }
    }

    pub fn menu(
        &mut self,
        title: &str,
        intro: &str,
        items: &[Choice<'_>],
        selected: usize,
    ) -> Result<std::result::Result<usize, Nav>> {
        self.menu_inner(title, intro, items, selected, Menu::Select)
    }

    pub fn search(
        &mut self,
        title: &str,
        intro: &str,
        items: &[Choice<'_>],
        selected: usize,
    ) -> Result<std::result::Result<usize, Nav>> {
        self.menu_inner(title, intro, items, selected, Menu::Search)
    }

    pub fn checklist(
        &mut self,
        title: &str,
        items: &[Choice<'_>],
        checked: &mut [bool],
        sizes: &[usize],
    ) -> Result<std::result::Result<(), Nav>> {
        debug_assert_eq!(items.len(), checked.len());
        debug_assert_eq!(items.len(), sizes.len());
        Ok(self
            .menu_inner(title, "", items, 0, Menu::Checklist { checked, sizes })?
            .map(|_| ()))
    }

    fn menu_inner(
        &mut self,
        title: &str,
        intro: &str,
        items: &[Choice<'_>],
        selected: usize,
        mut mode: Menu<'_>,
    ) -> Result<std::result::Result<usize, Nav>> {
        let search = matches!(mode, Menu::Search);
        let mut state = ListState::default().with_selected(Some(selected));
        let mut query = String::new();
        let mut current_preview = "";
        let mut picture = None;
        let l = self.lang;
        loop {
            let needle = query.to_lowercase();
            let matches: Vec<_> = items
                .iter()
                .enumerate()
                .filter(|(_, item)| !search || item.label.to_lowercase().contains(&needle))
                .collect();
            let selected_item = state
                .selected()
                .and_then(|i| matches.get(i))
                .map(|(_, item)| *item);
            let name = selected_item.map_or("", |item| item.preview);
            if name != current_preview {
                current_preview = name;
                picture = preview(name);
            }
            let mut hint = l.t(
                "↑↓ Select   Enter Continue   Esc Back   F1 Manual   F2 Shell   F10 Exit",
                "↑↓ Выбор   Enter Далее   Esc Назад   F1 Справка   F2 Консоль   F10 Выход",
            );
            let heading = match &mode {
                Menu::Search => format!("{intro}\n{} {query}", l.t("Filter:", "Поиск:")),
                Menu::Checklist { checked, sizes } => {
                    hint = l.t(
                        "↑↓ Move   Space Toggle   A All/none   Enter Continue   Esc Back",
                        "↑↓ Выбор   Пробел Вкл/выкл   A Все/ничего   Enter Далее   Esc Назад",
                    );
                    let selected = checked.iter().filter(|&&on| on).count();
                    if selected == 0 {
                        l.t(
                            "Select at least one group.",
                            "Выберите хотя бы одну группу.",
                        )
                        .into()
                    } else {
                        let count: usize = checked
                            .iter()
                            .zip(sizes.iter())
                            .filter_map(|(&on, &n)| on.then_some(n))
                            .sum();
                        format!(
                            "{} {selected}/{}   ·   {} {count}/{}",
                            l.t("Groups", "Группы"),
                            items.len(),
                            l.t("Tools", "Инструменты"),
                            sizes.iter().sum::<usize>()
                        )
                    }
                }
                _ => intro.to_owned(),
            };
            self.draw(hint, |frame, area| {
                let area = section(frame, area, title, &heading);
                let rows = matches.iter().map(|(index, item)| match &mode {
                    Menu::Checklist { checked, .. } => {
                        let mark = if checked[*index] { "[x]" } else { "[ ]" };
                        ListItem::new(format!("{mark} {}", item.label))
                    }
                    _ => ListItem::new(item.label),
                });
                let list = List::new(rows)
                    .highlight_symbol("› ")
                    .highlight_style(Style::new().fg(ACCENT).add_modifier(Modifier::REVERSED));
                let detail = selected_item.map_or("", |item| item.detail);
                if area.width >= 55 && (!detail.is_empty() || picture.is_some()) {
                    let [left, right] = Layout::default()
                        .direction(Direction::Horizontal)
                        .constraints([Constraint::Percentage(45), Constraint::Percentage(55)])
                        .areas(area);
                    frame.render_stateful_widget(list, left, &mut state);
                    let height = if picture.is_some() && right.height >= 8 {
                        right.height / 2
                    } else {
                        0
                    };
                    let [description, image] =
                        Layout::vertical([Constraint::Min(0), Constraint::Length(height)])
                            .areas(right);
                    frame.render_widget(
                        Paragraph::new(detail).wrap(Wrap { trim: true }),
                        description,
                    );
                    if let Some(pic) = &picture {
                        draw_preview(frame, image, pic);
                    }
                } else {
                    let height = if detail.is_empty() {
                        0
                    } else {
                        (area.height / 3).min(4)
                    };
                    let [list_area, description] =
                        Layout::vertical([Constraint::Min(0), Constraint::Length(height)])
                            .areas(area);
                    frame.render_stateful_widget(list, list_area, &mut state);
                    frame.render_widget(
                        Paragraph::new(detail).wrap(Wrap { trim: true }),
                        description,
                    );
                }
            })?;
            let key = Self::key()?;
            let last = matches.len().saturating_sub(1);
            let position = state.selected().unwrap_or(0);
            if let Menu::Checklist { checked, .. } = &mut mode {
                match key.code {
                    KeyCode::Char(' ') => {
                        checked[position] = !checked[position];
                        continue;
                    }
                    KeyCode::Char('a' | 'A' | 'ф' | 'Ф') => {
                        let all = checked.iter().all(|&on| on);
                        checked.fill(!all);
                        continue;
                    }
                    KeyCode::Enter if !checked.iter().any(|&on| on) => continue,
                    _ => {}
                }
            }
            match key.code {
                KeyCode::Up => state.select(Some(position.saturating_sub(1))),
                KeyCode::Down => state.select(Some((position + 1).min(last))),
                KeyCode::PageUp => state.select(Some(position.saturating_sub(8))),
                KeyCode::PageDown => state.select(Some((position + 8).min(last))),
                KeyCode::Home => state.select(Some(0)),
                KeyCode::End => state.select(Some(last)),
                KeyCode::Enter => {
                    if let Some((index, _)) = matches.get(position) {
                        return Ok(Ok(*index));
                    }
                }
                KeyCode::Backspace if search => {
                    query.pop();
                    state.select(Some(0));
                }
                KeyCode::Char(c)
                    if search
                        && !key
                            .modifiers
                            .intersects(KeyModifiers::CONTROL | KeyModifiers::ALT) =>
                {
                    query.push(c);
                    state.select(Some(0));
                }
                _ if !matches!(mode, Menu::Info) => {
                    if let Some(nav) = self.navigate(key)? {
                        return Ok(Err(nav));
                    }
                }
                KeyCode::Esc => return Ok(Err(Nav::Back)),
                _ => {}
            }
        }
    }

    pub fn form(
        &mut self,
        title: &str,
        intro: &str,
        fields: &mut [Field<'_>],
        validate: impl Fn(&[Field<'_>]) -> Option<String>,
    ) -> Result<std::result::Result<(), Nav>> {
        let l = self.lang;
        let mut state = ListState::default().with_selected(Some(0));
        let mut error = String::new();
        loop {
            let mut rows: Vec<_> = fields
                .iter()
                .map(|field| {
                    let value = match field.kind {
                        InputKind::Secret => "•".repeat(field.value.chars().count()),
                        InputKind::Text => field.value.to_string(),
                        InputKind::Options(values) => format!("‹ {} ›", values[field.selected]),
                    };
                    ListItem::new(format!("{}  {value}", field.label))
                })
                .collect();
            rows.push(ListItem::new(l.t("Continue", "Продолжить")));
            self.draw(
                l.t(
                    "Tab ↑↓ Fields   ←→ Options   Enter Continue   Esc Back   F10 Exit",
                    "Tab ↑↓ Поля   ←→ Опции   Enter Далее   Esc Назад   F10 Выход",
                ),
                |frame, area| {
                    let area = section(frame, area, title, intro);
                    let [body, message] = Layout::vertical([
                        Constraint::Min(0),
                        Constraint::Length(if error.is_empty() { 0 } else { 2 }),
                    ])
                    .areas(area);
                    let list = List::new(rows)
                        .highlight_symbol("› ")
                        .highlight_style(Style::new().fg(ACCENT).add_modifier(Modifier::REVERSED));
                    frame.render_stateful_widget(list, body, &mut state);
                    frame.render_widget(
                        Paragraph::new(error.as_str())
                            .style(Style::new().fg(Color::Red))
                            .wrap(Wrap { trim: true }),
                        message,
                    );
                },
            )?;
            let selected = state.selected().unwrap_or(0);
            let key = Self::key()?;
            match key.code {
                KeyCode::Up | KeyCode::BackTab => state.select(Some(selected.saturating_sub(1))),
                KeyCode::Down | KeyCode::Tab => {
                    state.select(Some((selected + 1) % (fields.len() + 1)))
                }
                KeyCode::Enter => {
                    if let Some(message) = validate(fields) {
                        error = message;
                    } else {
                        return Ok(Ok(()));
                    }
                }
                _ => {
                    if let Some(nav) = self.navigate(key)? {
                        return Ok(Err(nav));
                    }
                    if let Some(field) = fields.get_mut(selected) {
                        match (field.kind, key.code) {
                            (InputKind::Options(values), KeyCode::Right | KeyCode::Char(' ')) => {
                                field.selected = (field.selected + 1) % values.len()
                            }
                            (InputKind::Options(values), KeyCode::Left) => {
                                field.selected = (field.selected + values.len() - 1) % values.len()
                            }
                            (InputKind::Text | InputKind::Secret, KeyCode::Backspace) => {
                                // Zero the removed UTF-8 bytes before truncating.
                                let start = field.value.char_indices().next_back().map(|(i, _)| i);
                                if let Some(index) = start {
                                    let length = field.value.len() - index;
                                    field.value.replace_range(index.., &"\0".repeat(length));
                                    field.value.truncate(index);
                                }
                            }
                            (InputKind::Text | InputKind::Secret, KeyCode::Char(c))
                                if !c.is_control()
                                    && !key
                                        .modifiers
                                        .intersects(KeyModifiers::CONTROL | KeyModifiers::ALT)
                                    && field.value.len() + c.len_utf8() <= 512 =>
                            {
                                field.value.push(c)
                            }
                            _ => {}
                        }
                    }
                }
            }
        }
    }
}

impl Drop for Ui {
    fn drop(&mut self) {
        self.leave();
    }
}

pub fn section(frame: &mut Frame<'_>, area: Rect, title: &str, intro: &str) -> Rect {
    let count = if intro.is_empty() {
        0
    } else {
        intro
            .lines()
            .map(|line| {
                (line.chars().count() as u16)
                    .div_ceil(area.width.max(1))
                    .max(1)
            })
            .sum::<u16>()
    };
    let [header, body] = Layout::vertical([
        Constraint::Length((count + 2).min(area.height.saturating_sub(1))),
        Constraint::Min(0),
    ])
    .areas(area);
    let mut lines = vec![Line::styled(
        title,
        Style::new().fg(ACCENT).add_modifier(Modifier::BOLD),
    )];
    lines.extend(intro.lines().map(Line::from));
    frame.render_widget(
        Paragraph::new(Text::from(lines)).wrap(Wrap { trim: true }),
        header,
    );
    body
}

fn preview(name: &str) -> Option<image::RgbImage> {
    if name.is_empty() {
        return None;
    }
    let dir = option_env!("NIXITH_SCREENSHOTS").unwrap_or("../../branding/screenshots");
    let path = Path::new(dir).join(format!("{name}.png"));
    image::open(path)
        .ok()
        .map(|img| img.thumbnail(80, 60).to_rgb8())
}

fn draw_preview(frame: &mut Frame<'_>, area: Rect, source: &image::RgbImage) {
    if area.is_empty() {
        return;
    }
    let width = area.width.min(50);
    let height = (area.height * 2).min(width * 5 / 8).max(1);
    let pic = image::imageops::resize(
        source,
        width.into(),
        height.into(),
        image::imageops::FilterType::Triangle,
    );
    let true_color = std::env::var("COLORTERM")
        .is_ok_and(|value| matches!(value.as_str(), "truecolor" | "24bit"));
    let color = |x, y| {
        let [r, g, b] = pic.get_pixel(x, y).0;
        if true_color {
            Color::Rgb(r, g, b)
        } else {
            const COLORS: [Color; 8] = [
                Color::Black,
                Color::Blue,
                Color::Green,
                Color::Cyan,
                Color::Red,
                Color::Magenta,
                Color::Yellow,
                Color::Gray,
            ];
            COLORS[usize::from(r > 100) * 4 + usize::from(g > 100) * 2 + usize::from(b > 100)]
        }
    };
    for row in 0..height.div_ceil(2) {
        for col in 0..width {
            if let Some(cell) = frame.buffer_mut().cell_mut((area.x + col, area.y + row)) {
                let x = u32::from(col);
                let y = u32::from(row * 2);
                cell.set_char('▀')
                    .set_fg(color(x, y))
                    .set_bg(color(x, (y + 1).min(pic.height() - 1)));
            }
        }
    }
}
