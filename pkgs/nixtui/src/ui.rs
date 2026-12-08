use crate::{App, PAGES, Page, Popup};
use ratatui::{
    Frame,
    layout::{Constraint, Direction, Layout, Rect},
    style::{Color, Modifier, Style},
    text::{Line, Span, Text},
    widgets::{Block, Borders, Clear, List, ListItem, ListState, Padding, Paragraph, Wrap},
};

const BG: Color = Color::Indexed(233);
const PANEL: Color = Color::Indexed(235);
const SELECT: Color = Color::Indexed(23);
const FG: Color = Color::Indexed(255);
const DIM: Color = Color::Indexed(248);
const EDGE: Color = Color::Indexed(239);
const MINT: Color = Color::Indexed(116);
const AMBER: Color = Color::Indexed(222);
const RED: Color = Color::Indexed(210);

fn fg(color: Color) -> Style {
    Style::default().fg(color)
}
fn bold(color: Color) -> Style {
    fg(color).add_modifier(Modifier::BOLD)
}
fn panel(title: &str) -> Block<'_> {
    Block::default()
        .title(Line::styled(format!(" {title} "), bold(MINT)))
        .borders(Borders::ALL)
        .border_style(fg(EDGE))
        .padding(Padding::horizontal(1))
        .style(fg(FG).bg(PANEL))
}

pub fn draw(frame: &mut Frame<'_>, app: &App) {
    let area = frame.area();
    frame.render_widget(Block::default().style(fg(FG).bg(BG)), area);
    if area.width < 42 || area.height < 12 {
        frame.render_widget(
            Paragraph::new("Resize the terminal to continue.  q Quit").style(bold(MINT)),
            area,
        );
        return;
    }
    let [header, body, footer] = Layout::vertical([
        Constraint::Length(3),
        Constraint::Min(6),
        Constraint::Length(3),
    ])
    .areas(area);
    let identity = Line::from(vec![
        Span::styled("  nixtui  ", bold(MINT).bg(SELECT)),
        Span::styled("   NixithOS", bold(FG)),
        Span::styled(format!("   /   {}", app.page.label()), fg(DIM)),
        Span::styled(if app.backend.root { "   root" } else { "" }, bold(AMBER)),
    ]);
    frame.render_widget(
        Paragraph::new(identity).block(Block::default().padding(Padding::new(0, 0, 1, 0))),
        header,
    );
    let content = if body.width >= 76 {
        let [nav, content] = Layout::horizontal([Constraint::Length(23), Constraint::Min(48)])
            .spacing(1)
            .areas(body);
        let nav_items: Vec<_> = PAGES
            .iter()
            .enumerate()
            .map(|(index, page)| {
                let active = *page == app.page;
                ListItem::new(Line::from(vec![
                    Span::styled(
                        format!(" {} ", index + 1),
                        if active { bold(MINT) } else { fg(DIM) },
                    ),
                    Span::styled(
                        format!(" {}", page.label()),
                        if active { bold(FG) } else { fg(FG) },
                    ),
                ]))
                .style(if active {
                    Style::default().bg(SELECT)
                } else {
                    Style::default()
                })
            })
            .collect();
        frame.render_widget(List::new(nav_items).block(panel("Sections")), nav);
        content
    } else {
        body
    };
    render_page(frame, content, app);
    render_footer(frame, footer, app);
    if let Some(popup) = &app.popup {
        render_popup(frame, area, popup, app.backend.root);
    }
}

fn render_page(frame: &mut Frame<'_>, area: Rect, app: &App) {
    match app.page {
        Page::Generations => {
            let generations = &app.generations;
            let [list_area, detail_area] =
                Layout::vertical([Constraint::Min(3), Constraint::Length(3)]).areas(area);
            let rows: Vec<_> = generations
                .iter()
                .map(|generation| {
                    ListItem::new(Line::from(vec![
                        Span::styled(format!("{:>5}  ", generation.number), bold(MINT)),
                        Span::styled(format!("{}  ", generation.date), fg(DIM)),
                        Span::raw(format!("{}  ", generation.version)),
                        Span::styled(&generation.flags, bold(AMBER)),
                    ]))
                })
                .collect();
            let detail = generations
                .get(app.selected)
                .map(|generation| generation.target.as_str())
                .unwrap_or("No saved system generations.");
            render_list(
                frame,
                list_area,
                "Saved generations",
                rows,
                app.selected,
                "No generations found",
            );
            frame.render_widget(
                Paragraph::new(detail)
                    .style(fg(DIM))
                    .block(panel("Store path")),
                detail_area,
            );
        }
        Page::Services => {
            let title = [
                "Failed services",
                "All services",
                "Active services",
                "Inactive services",
            ][app.service_mode];
            let rows = app
                .filtered_services()
                .into_iter()
                .map(|service| {
                    let color = match service.state.as_str() {
                        "failed" => RED,
                        "active" => MINT,
                        _ => DIM,
                    };
                    ListItem::new(Line::from(vec![
                        Span::styled(format!("{:<10}", service.state), bold(color)),
                        Span::raw(format!("{}  ", service.name)),
                        Span::styled(
                            format!("{} · {}", service.substate, service.description),
                            fg(DIM),
                        ),
                    ]))
                })
                .collect();
            let empty = if app.filter.is_empty() {
                "No services in this view"
            } else {
                "No services match the filter"
            };
            render_list(frame, area, title, rows, app.selected, empty);
        }
        Page::Config => render_config(frame, area, app),
        page => {
            let title = match page {
                Page::Doctor => "System health",
                Page::Delta => "Generation comparison",
                Page::Store => "Garbage collection",
                Page::Manual if app.language == "ru" => "Руководство NixithOS · RU",
                Page::Manual => "NixithOS handbook · EN",
                _ => unreachable!(),
            };
            let text = if app.text.is_empty() && app.busy {
                "Reading data…"
            } else {
                &app.text
            };
            frame.render_widget(
                Paragraph::new(styled_text(text))
                    .block(panel(title))
                    .wrap(Wrap { trim: false })
                    .scroll((app.scroll, 0)),
                area,
            );
        }
    }
}

fn render_config(frame: &mut Frame<'_>, area: Rect, app: &App) {
    let Some(config) = &app.config else {
        frame.render_widget(
            Paragraph::new("Reading configuration…").block(panel("Configuration")),
            area,
        );
        return;
    };
    let [head, list] = Layout::vertical([Constraint::Length(5), Constraint::Min(3)]).areas(area);
    let state = if !config.supported {
        "Quick editor needs the default file-based configuration."
    } else {
        "Install by package or service name. Review the build before applying."
    };
    let info = Text::from(vec![
        Line::styled(config.configuration.display().to_string(), bold(FG)),
        Line::styled(state, fg(DIM)),
    ]);
    frame.render_widget(
        Paragraph::new(info)
            .block(panel("System configuration"))
            .wrap(Wrap { trim: true }),
        head,
    );
    let rows = app
        .config_entries()
        .into_iter()
        .map(|(name, enabled)| {
            let (tag, color, path) = match enabled {
                Some(true) => ("ON", MINT, format!("services.{name}.enable")),
                Some(false) => ("OFF", AMBER, format!("services.{name}.enable")),
                None => ("APP", MINT, name.to_owned()),
            };
            ListItem::new(Line::from(vec![
                Span::styled(format!("{tag:<6}"), bold(color)),
                Span::raw(path),
            ]))
        })
        .collect();
    render_list(
        frame,
        list,
        "Service overrides and applications",
        rows,
        app.selected,
        "No managed entries yet",
    );
}

fn render_list<'a>(
    frame: &mut Frame<'_>,
    area: Rect,
    title: &'a str,
    rows: Vec<ListItem<'a>>,
    selected: usize,
    empty: &'a str,
) {
    if rows.is_empty() {
        frame.render_widget(
            Paragraph::new(empty).style(fg(DIM)).block(panel(title)),
            area,
        );
        return;
    }
    let mut state = ListState::default().with_selected(Some(selected.min(rows.len() - 1)));
    frame.render_stateful_widget(
        List::new(rows)
            .block(panel(title))
            .highlight_symbol("› ")
            .highlight_style(bold(FG).bg(SELECT)),
        area,
        &mut state,
    );
}

fn styled_text(text: &str) -> Text<'_> {
    Text::from(
        text.lines()
            .map(|line| {
                let line = line.replace('\t', "  ");
                let heading = line.trim_start_matches('#').trim_start();
                if line.starts_with('#')
                    || matches!(
                        line.as_str(),
                        "Failed services" | "Store size (NAR)" | "System services" | "Packages"
                    )
                {
                    Line::styled(heading.to_owned(), bold(MINT))
                } else if line.trim_start().starts_with("Added ") {
                    Line::styled(line, fg(MINT))
                } else if line.trim_start().starts_with("Removed ") {
                    Line::styled(line, fg(RED))
                } else if line.trim_start().starts_with("Changed ") {
                    Line::styled(line, fg(AMBER))
                } else {
                    Line::styled(line, fg(FG))
                }
            })
            .collect::<Vec<_>>(),
    )
}

fn render_footer(frame: &mut Frame<'_>, area: Rect, app: &App) {
    let first = if app.busy {
        "Reading…"
    } else if !app.status.is_empty() {
        app.status.as_str()
    } else {
        "1–7 Sections   Tab Next   F1 Handbook   q Quit"
    };
    let help = match app.page {
        Page::Doctor => "↑↓ Scroll   r Refresh",
        Page::Generations => "↑↓ Select   t Test   b Next boot   s Switch   x Delete   r Refresh",
        Page::Services => {
            "Enter Logs   w Why   g Dependencies   G Dependents\n/ Filter   f Scope   s Start   r Restart   x Stop   R Refresh"
        }
        Page::Delta => "↑↓ Scroll   c Choose two generations   r Refresh",
        Page::Store => "p Preview unreachable paths   g Collect garbage   r Refresh",
        Page::Config => {
            "a Install   s Enable   d Disable   x Remove   e Edit file\nf Full rebuild   o --only   v Check   t Test   b Next boot"
        }
        Page::Manual => "↑↓ Scroll   PgUp/PgDn   l Change language",
    };
    let mut lines = vec![Line::styled(
        first,
        bold(if app.status.is_empty() { MINT } else { AMBER }),
    )];
    lines.extend(help.lines().map(|line| Line::styled(line, fg(DIM))));
    frame.render_widget(
        Paragraph::new(lines).block(Block::default().padding(Padding::horizontal(1))),
        area,
    );
}

fn render_popup(frame: &mut Frame<'_>, screen: Rect, popup: &Popup, root: bool) {
    let (width, height) = match popup {
        Popup::Text { .. } => (90, 26),
        Popup::Confirm(_) => (76, 13),
        Popup::Input(..) => (70, 8),
    };
    let width = width.min(screen.width.saturating_sub(4));
    let height = height.min(screen.height.saturating_sub(2));
    let area = Rect::new(
        (screen.width - width) / 2,
        (screen.height - height) / 2,
        width,
        height,
    );
    frame.render_widget(Clear, area);
    match popup {
        Popup::Confirm(action) => {
            let mut lines = vec![Line::styled(action.title(), bold(AMBER)), Line::default()];
            lines.extend(
                action
                    .detail(root)
                    .lines()
                    .map(|line| Line::styled(line.to_owned(), fg(FG))),
            );
            lines.push(Line::default());
            if action.can_toggle_scope() {
                lines.push(Line::styled("o Full / --only   m Activation mode", fg(DIM)));
            } else if action.can_toggle_mode() {
                lines.push(Line::styled("m Activation mode", fg(DIM)));
            }
            lines.push(Line::styled("y Confirm  •  Esc / Enter Cancel", bold(MINT)));
            frame.render_widget(
                Paragraph::new(lines)
                    .block(panel("Confirm action"))
                    .wrap(Wrap { trim: true }),
                area,
            );
        }
        Popup::Input(kind, value) => {
            let text = Text::from(vec![
                Line::styled(kind.prompt(), fg(DIM)),
                Line::default(),
                Line::styled(format!("{value}▏"), bold(FG)),
                Line::default(),
                Line::styled("Enter Accept  •  Ctrl+U Clear  •  Esc Cancel", fg(MINT)),
            ]);
            frame.render_widget(
                Paragraph::new(text)
                    .block(panel(kind.title()))
                    .wrap(Wrap { trim: true }),
                area,
            );
        }
        Popup::Text {
            title,
            text,
            scroll,
        } => {
            let [inner, status] = Layout::default()
                .direction(Direction::Vertical)
                .constraints([Constraint::Min(3), Constraint::Length(1)])
                .areas(area);
            frame.render_widget(
                Paragraph::new(styled_text(text))
                    .block(panel(title))
                    .wrap(Wrap { trim: false })
                    .scroll((*scroll, 0)),
                inner,
            );
            frame.render_widget(
                Paragraph::new(" ↑↓ Scroll   Esc Close").style(bold(MINT).bg(PANEL)),
                status,
            );
        }
    }
}
