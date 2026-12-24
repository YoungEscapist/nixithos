use crate::preview::{Display, Picture};
use std::io::{self, Stdout};
use std::process::Command;

use crossterm::{
    event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers},
    execute, terminal,
};
use ratatui::{
    Frame, Terminal,
    backend::CrosstermBackend,
    layout::{Constraint, Layout, Margin, Rect},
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

// Keep each key and its meaning together, including on an 80 or 60 column VT.
fn shortcuts(hint: &str, width: u16) -> Vec<Line<'_>> {
    let width = usize::from(width);
    if Line::from(hint).width() <= width {
        return vec![Line::from(hint)];
    }
    let mut rows = Vec::new();
    let mut row = String::new();
    for item in hint.split("   ") {
        if !row.is_empty() {
            if Line::from(row.as_str()).width() + 1 + Line::from(item).width() > width {
                rows.push(Line::from(std::mem::take(&mut row)));
            } else {
                row.push(' ');
            }
        }
        row.push_str(item);
    }
    rows.push(Line::from(row));
    rows
}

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
            let hints = shortcuts(hint, area.width);
            let [body, footer] =
                Layout::vertical([Constraint::Min(0), Constraint::Length(hints.len() as u16)])
                    .areas(area);
            frame.render_widget(Paragraph::new(hints).style(Style::new().fg(ACCENT)), footer);
            if selected > 0
                && body.width >= 86
                && body.height >= steps.len() as u16
                && !steps.is_empty()
            {
                let [sidebar, main] =
                    Layout::horizontal([Constraint::Length(23), Constraint::Min(0)]).areas(body);
                let roomy = body.height >= steps.len() as u16 + 6;
                let items = steps.iter().enumerate().map(|(i, &(en, ru))| {
                    let style = if i == selected {
                        Style::new().fg(ACCENT).add_modifier(Modifier::BOLD)
                    } else {
                        Style::default()
                    };
                    ListItem::new(format!(
                        "{} {} {}",
                        if roomy && matches!(i, 0 | 4 | 8 | 12 | 16 | 19) {
                            "\n"
                        } else {
                            ""
                        },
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
        let mut display = Display::Cells;
        let mut zoom = false;
        let with_preview = items.iter().any(|item| !item.preview.is_empty());
        if with_preview {
            display = Display::detect();
        }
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
                picture = Picture::load(name);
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
            if picture.is_some() && name != "logo" {
                hint = if zoom {
                    l.t(
                        "F3 / Enter / Esc  Close preview",
                        "F3 / Enter / Esc  Закрыть просмотр",
                    )
                } else if name.starts_with("init-") {
                    l.t(
                        "↑↓ Select   F3 Logo   Enter Continue   Esc Back   F1 Help   F2 Shell",
                        "↑↓ Выбор   F3 Логотип   Enter Далее   Esc Назад   F1 Справка   F2 Консоль",
                    )
                } else {
                    l.t(
                        "↑↓ Select   F3 Preview   Enter Continue   Esc Back   F1 Help   F2 Shell",
                        "↑↓ Выбор   F3 Снимок   Enter Далее   Esc Назад   F1 Справка   F2 Консоль",
                    )
                };
            }
            let mut overlay = None;
            let mut render = |frame: &mut Frame<'_>, area: Rect| {
                if let Some(pic) = &picture {
                    if matches!(display, Display::Cells) {
                        pic.draw_cells(frame, area);
                    } else {
                        overlay = Some(area);
                    }
                }
            };
            self.draw(hint, |frame, area| {
                if zoom {
                    let screen = frame.area();
                    let [image, footer] =
                        Layout::vertical([Constraint::Min(0), Constraint::Length(1)]).areas(screen);
                    frame.render_widget(ratatui::widgets::Clear, screen);
                    frame.render_widget(
                        Paragraph::new(format!(
                            " {}     {hint}",
                            selected_item.map_or("", |v| v.label)
                        ))
                        .style(Style::new().fg(ACCENT)),
                        footer,
                    );
                    render(frame, image);
                    return;
                }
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
                if name == "logo" && area.width >= 36 && area.height >= 12 {
                    // The initial language picker has no sidebar. Keep both
                    // languages, the mark and the release in one visual group.
                    let height = 16.min(area.height.saturating_sub(9));
                    let top = (area.height - height - 8) / 2;
                    let [_, logo, _, text, _, languages, _] = Layout::vertical([
                        Constraint::Length(top),
                        Constraint::Length(height),
                        Constraint::Length(1),
                        Constraint::Length(3),
                        Constraint::Length(1),
                        Constraint::Length(2),
                        Constraint::Min(0),
                    ])
                    .areas(area);
                    render(frame, logo);
                    let mut lines = heading.lines().map(Line::from).collect::<Vec<_>>();
                    if let Some(first) = lines.first_mut() {
                        first.style = Style::new().fg(ACCENT).add_modifier(Modifier::BOLD);
                    }
                    frame.render_widget(Paragraph::new(lines).centered(), text);
                    let choices = languages.inner(Margin {
                        horizontal: languages.width.saturating_sub(20) / 2,
                        vertical: 0,
                    });
                    frame.render_stateful_widget(list, choices, &mut state);
                    return;
                }
                let area = section(frame, area, title, &heading);
                let detail = selected_item.map_or("", |item| item.detail);
                let has_side = with_preview || items.iter().any(|v| !v.detail.is_empty());
                if !has_side {
                    frame.render_stateful_widget(list, area, &mut state);
                    return;
                }
                // Give labels enough width to include version numbers. The
                // description follows the screenshot with a single blank row.
                let label_width = items
                    .iter()
                    .map(|item| Line::from(item.label).width())
                    .max()
                    .unwrap_or_default() as u16
                    + if matches!(mode, Menu::Checklist { .. }) {
                        7
                    } else {
                        3
                    };
                let (choices, details) = if area.width >= 67 {
                    let width = label_width.max(24).min(area.width / 2);
                    let [choices, _, details] = Layout::horizontal([
                        Constraint::Length(width),
                        Constraint::Length(3),
                        Constraint::Min(0),
                    ])
                    .areas(area);
                    (choices, details)
                } else {
                    let [choices, _, details] = Layout::vertical([
                        Constraint::Length((matches.len() as u16).min(area.height / 2).max(1)),
                        Constraint::Length(1),
                        Constraint::Min(0),
                    ])
                    .areas(area);
                    (choices, details)
                };
                frame.render_stateful_widget(list, choices, &mut state);
                let paragraph = Paragraph::new(detail).wrap(Wrap { trim: true });
                let Some(pic) = &picture else {
                    let text = Rect {
                        width: details.width.min(72),
                        ..details
                    };
                    frame.render_widget(paragraph, text);
                    return;
                };
                let rows = if detail.is_empty() || details.is_empty() {
                    0
                } else {
                    paragraph.line_count(details.width) as u16
                };
                let gap = u16::from(rows > 0);
                let max_h = details.height.saturating_sub(rows + gap);
                if max_h < 3 {
                    frame.render_widget(paragraph, details);
                    return;
                }
                let space = Rect {
                    height: max_h,
                    ..details
                };
                let height = pic.rows(space, display);
                let [image, _, description] = Layout::vertical([
                    Constraint::Length(height),
                    Constraint::Length(gap),
                    Constraint::Min(0),
                ])
                .areas(details);
                render(frame, image);
                frame.render_widget(paragraph, description);
            })?;
            let painted = overlay.is_some();
            if let (Some(area), Some(pic)) = (overlay, &picture)
                && pic.overlay(area, display).is_err()
            {
                display = Display::Cells;
                self.terminal.clear()?;
                continue;
            }
            let key = Self::key()?;
            if painted {
                self.terminal.clear()?;
            }
            if key.code == KeyCode::Null && with_preview {
                display = Display::detect();
            }
            if zoom {
                if matches!(key.code, KeyCode::F(3) | KeyCode::Enter | KeyCode::Esc) {
                    zoom = false;
                } else if let Some(nav) = self.navigate(key)? {
                    return Ok(Err(nav));
                }
                continue;
            }
            if key.code == KeyCode::F(3) && picture.is_some() && name != "logo" {
                zoom = true;
                continue;
            }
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
                            (InputKind::Text, KeyCode::Char('u'))
                                if key.modifiers.contains(KeyModifiers::CONTROL) =>
                            {
                                field.value.clear()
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
    let area = area.inner(Margin {
        horizontal: if area.width >= 80 { 3 } else { 1 },
        vertical: u16::from(area.height >= 26),
    });
    let count = if intro.is_empty() {
        0
    } else {
        Paragraph::new(intro)
            .wrap(Wrap { trim: true })
            .line_count(area.width.max(1)) as u16
    };
    // Give the list the row occupied by the title margin on short terminals.
    // The footer may need a second line when the terminal is also narrow.
    let margin = u16::from(area.height >= 18);
    let [header, body] = Layout::vertical([
        Constraint::Length((count + 1 + margin).min(area.height.saturating_sub(1))),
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

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn narrow_footer_preserves_every_shortcut() {
        let hint = "↑↓ Выбор   F3 Снимок   Enter Далее   Esc Назад   F1 Справка   F2 Консоль";
        for width in [58, 66, 78, 118] {
            let lines = shortcuts(hint, width);
            assert!(lines.iter().all(|line| line.width() <= width.into()));
            for item in hint.split("   ") {
                assert!(lines.iter().any(|line| line.to_string().contains(item)));
            }
        }
    }
}
