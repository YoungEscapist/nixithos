// Keep decoded screenshots at their original resolution. The final rectangle
// and actual cell size determine the one downscale we need.
use std::{
    env,
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

use crossterm::{cursor, queue, terminal};
use image::{RgbImage, imageops};
use ratatui::{Frame, layout::Rect, style::Color};

pub struct Picture {
    path: PathBuf,
    rgb: RgbImage,
}

#[derive(Clone, Copy)]
pub enum Display {
    Console {
        helper: &'static str,
        cell: (u32, u32),
    },
    Sixel {
        encoder: &'static str,
        cell: (u32, u32),
    },
    Cells,
}

impl Display {
    pub fn detect() -> Self {
        let term = env::var("TERM").unwrap_or_default();
        if term == "linux"
            && let Some(helper) = option_env!("NIXITH_FRAMEBUFFER")
            && let Ok(result) = Command::new(helper).stderr(Stdio::inherit()).output()
            && result.status.success()
        {
            let dims: Vec<u32> = String::from_utf8_lossy(&result.stdout)
                .split_whitespace()
                .filter_map(|s| s.parse().ok())
                .collect();
            if let &[cols, rows, w, h] = dims.as_slice()
                && terminal::size().is_ok_and(|(x, y)| (u32::from(x), u32::from(y)) == (cols, rows))
                && w > 0
                && h > 0
            {
                return Self::Console {
                    helper,
                    cell: (w, h),
                };
            }
        }
        // foot advertises SIXEL. Never send graphics escapes to arbitrary
        // terminals, multiplexers, serial consoles or redirected output.
        if (term == "foot" || term.starts_with("foot-"))
            && let Some(encoder) = option_env!("NIXITH_SIXEL")
            && let Ok(size) = terminal::window_size()
            && size.columns > 0
            && size.rows > 0
        {
            let w = size.width / size.columns;
            let h = size.height / size.rows;
            if w > 0 && h > 0 {
                return Self::Sixel {
                    encoder,
                    cell: (w.into(), h.into()),
                };
            }
        }
        Self::Cells
    }

    fn cell(self) -> (u32, u32) {
        match self {
            Self::Console { cell, .. } | Self::Sixel { cell, .. } => cell,
            Self::Cells => (1, 2),
        }
    }
}

fn fit((w, h): (u32, u32), (max_w, max_h): (u32, u32)) -> (u32, u32) {
    if max_w == 0 || max_h == 0 {
        return (0, 0);
    }
    let factor = (max_w as f64 / w as f64).min(max_h as f64 / h as f64);
    (
        (w as f64 * factor).round().max(1.0) as u32,
        (h as f64 * factor).round().max(1.0) as u32,
    )
}

impl Picture {
    pub fn load(name: &str) -> Option<Self> {
        if name.is_empty() {
            return None;
        }
        let dir = option_env!("NIXITH_SCREENSHOTS").unwrap_or("../../branding/screenshots");
        let path = Path::new(dir).join(format!("{name}.png"));
        let rgb = image::open(&path).ok()?.into_rgb8();
        Some(Self { path, rgb })
    }

    pub fn rows(&self, area: Rect, display: Display) -> u16 {
        let (cw, ch) = display.cell();
        let (_, h) = fit(
            self.rgb.dimensions(),
            (u32::from(area.width) * cw, u32::from(area.height) * ch),
        );
        h.div_ceil(ch) as u16
    }

    pub fn draw_cells(&self, frame: &mut Frame<'_>, area: Rect) {
        if area.is_empty() {
            return;
        }
        let (width, height) = fit(
            self.rgb.dimensions(),
            (area.width.into(), u32::from(area.height) * 2),
        );
        let linux = env::var("TERM").is_ok_and(|v| v == "linux");
        // Some console fonts lack the Unicode upper half block. Use one
        // solid background per cell there, retaining the aspect ratio.
        let pic = self.rgb_thumbnail(width, if linux { height.div_ceil(2) } else { height });
        let x0 = area.x + (area.width - width as u16) / 2;
        let y0 = area.y + (area.height - height.div_ceil(2) as u16) / 2;
        let color = |x, y| {
            let [r, g, b] = pic.get_pixel(x, y).0;
            if linux {
                // Approximate dark scenes with the nearest console colour.
                const PALETTE: [(Color, [i32; 3]); 8] = [
                    (Color::Black, [0, 0, 0]),
                    (Color::Blue, [0, 0, 170]),
                    (Color::Green, [0, 170, 0]),
                    (Color::Cyan, [0, 170, 170]),
                    (Color::Red, [170, 0, 0]),
                    (Color::Magenta, [170, 0, 170]),
                    (Color::Yellow, [170, 85, 0]),
                    (Color::Gray, [170, 170, 170]),
                ];
                PALETTE
                    .iter()
                    .min_by_key(|(_, p)| {
                        (i32::from(r) - p[0]).pow(2)
                            + (i32::from(g) - p[1]).pow(2)
                            + (i32::from(b) - p[2]).pow(2)
                    })
                    .unwrap()
                    .0
            } else {
                Color::Rgb(r, g, b)
            }
        };
        for row in 0..height.div_ceil(2) {
            for x in 0..width {
                if let Some(cell) = frame
                    .buffer_mut()
                    .cell_mut((x0 + x as u16, y0 + row as u16))
                {
                    if linux {
                        cell.set_char(' ').set_bg(color(x, row));
                    } else {
                        cell.set_char('▀')
                            .set_fg(color(x, 2 * row))
                            .set_bg(color(x, (2 * row + 1).min(height - 1)));
                    }
                }
            }
        }
    }

    fn rgb_thumbnail(&self, w: u32, h: u32) -> RgbImage {
        if self.rgb.width() > w * 3 {
            imageops::thumbnail(&self.rgb, w, h)
        } else {
            imageops::resize(&self.rgb, w, h, imageops::FilterType::Triangle)
        }
    }

    // Run after ratatui has flushed its text buffer. Keep the image inside
    // the reserved cells, including at unusual resolutions and font sizes.
    pub fn overlay(&self, area: Rect, display: Display) -> io::Result<()> {
        if area.is_empty() {
            return Ok(());
        }
        let (cw, ch) = display.cell();
        let (mw, mh) = (u32::from(area.width) * cw, u32::from(area.height) * ch);
        let (w, h) = fit(self.rgb.dimensions(), (mw, mh));
        let x = u32::from(area.x) * cw + (mw - w) / 2;
        let y = u32::from(area.y) * ch + (mh - h) / 2;
        match display {
            Display::Cells => return Ok(()),
            Display::Console { helper, .. } => {
                let rgb = self.rgb_thumbnail(w, h);
                let mut child = Command::new(helper)
                    .args([x, y, w, h].map(|v| v.to_string()))
                    .stdin(Stdio::piped())
                    .stdout(Stdio::null())
                    .spawn()?;
                let write = child.stdin.take().unwrap().write_all(rgb.as_raw());
                let status = child.wait()?;
                write?;
                if status.success() {
                    return Ok(());
                }
            }
            Display::Sixel { encoder, .. } => {
                let out = Command::new(encoder)
                    .args([
                        "-S",
                        "-p",
                        "256",
                        "-r",
                        "bilinear",
                        "-w",
                        &w.to_string(),
                        "-h",
                        &h.to_string(),
                    ])
                    .arg(&self.path)
                    .output()?;
                if out.status.success() && !out.stdout.is_empty() {
                    let mut stream = io::stdout().lock();
                    queue!(
                        stream,
                        cursor::SavePosition,
                        cursor::MoveTo((x / cw) as u16, (y / ch) as u16)
                    )?;
                    stream.write_all(&out.stdout)?;
                    queue!(stream, cursor::RestorePosition)?;
                    return stream.flush();
                }
            }
        }
        Err(io::Error::other("Preview unavailable"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fit_preserves_proportions_and_bounds() {
        assert_eq!(fit((1600, 1000), (600, 480)), (600, 375));
        assert_eq!(fit((1600, 1000), (640, 300)), (480, 300));
        assert_eq!(fit((512, 512), (500, 200)), (200, 200));
        assert_eq!(fit((1600, 1000), (0, 300)), (0, 0));
        assert_eq!(fit((1600, 1000), (1, 1)), (1, 1));
    }
}
