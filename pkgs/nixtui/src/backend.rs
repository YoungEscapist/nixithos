use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    env, io,
    path::PathBuf,
    process::{Command, Stdio},
};

#[derive(Clone, Debug)]
pub struct Generation {
    pub number: u64,
    pub date: String,
    pub version: String,
    pub flags: String,
    pub target: String,
}

impl Generation {
    pub fn from_row(row: &str) -> Option<Self> {
        let mut fields = row.split('\t');
        Some(Self {
            number: fields.next()?.parse().ok()?,
            date: fields.next()?.into(),
            version: fields.next()?.into(),
            flags: fields.next()?.replace(',', " · "),
            target: fields.next()?.into(),
        })
    }
}

#[derive(Clone, Debug)]
pub struct Service {
    pub name: String,
    pub state: String,
    pub substate: String,
    pub description: String,
}

pub enum ServiceDetail {
    Logs,
    Why,
    Graph,
    Dependents,
}

impl Service {
    pub fn from_row(row: &str) -> Option<Self> {
        let mut fields = row.split_whitespace();
        let name = fields.next()?;
        if !name.ends_with(".service") {
            return None;
        }
        fields.next()?; // load state
        Some(Self {
            name: name.into(),
            state: fields.next()?.into(),
            substate: fields.next()?.into(),
            description: fields.collect::<Vec<_>>().join(" "),
        })
    }
}

#[derive(Clone, Debug, Default, PartialEq, Deserialize, Serialize)]
pub struct Settings {
    pub services: BTreeMap<String, bool>,
    pub packages: BTreeSet<String>,
}

#[derive(Debug, Deserialize)]
pub struct Config {
    pub configuration: PathBuf,
    pub flake: bool,
    pub fingerprint: String,
    pub settings: Settings,
    pub supported: bool,
}

#[derive(Clone, Debug)]
pub struct Backend {
    report: PathBuf,
    control: PathBuf,
    nixith: PathBuf,
    nix_store: PathBuf,
    pub root: bool,
}

impl Backend {
    pub fn from_env() -> io::Result<Self> {
        fn path(key: &str) -> io::Result<PathBuf> {
            env::var_os(key).map(PathBuf::from).ok_or_else(|| {
                io::Error::other(format!("Missing {key}. Use the packaged nixtui launcher."))
            })
        }
        Ok(Self {
            report: path("NIXTUI_REPORT")?,
            control: path("NIXTUI_CONTROL")?,
            nixith: path("NIXTUI_NIXITH")?,
            nix_store: path("NIXTUI_NIX_STORE")?,
            // geteuid takes no arguments and reads this process's effective ID.
            root: unsafe { libc::geteuid() == 0 },
        })
    }

    pub fn report(&self, args: &[&str]) -> Result<String, String> {
        capture(Command::new(&self.report).args(args))
    }

    pub fn services(&self) -> Result<String, String> {
        capture(Command::new("systemctl").args([
            "--no-pager",
            "--plain",
            "--no-legend",
            "--all",
            "--type=service",
            "list-units",
        ]))
    }

    pub fn service_detail(&self, unit: &str, detail: ServiceDetail) -> String {
        let output = match detail {
            ServiceDetail::Logs => capture(Command::new("systemctl").args([
                "--no-pager",
                "--lines=60",
                "status",
                "--",
                unit,
            ])),
            ServiceDetail::Why => capture(Command::new(&self.nixith).args(["why", unit])),
            ServiceDetail::Graph | ServiceDetail::Dependents => {
                let mut command = Command::new(&self.nixith);
                command.args(["graph", "--text", "--from", unit]);
                if matches!(detail, ServiceDetail::Dependents) {
                    command.arg("--reverse");
                }
                capture(&mut command)
            }
        };
        output.unwrap_or_else(|output| output)
    }

    fn privileged(&self, executable: &std::path::Path) -> Command {
        if self.root {
            Command::new(executable)
        } else {
            let mut command = Command::new("sudo");
            command.arg("--").arg(executable);
            command
        }
    }

    pub fn action_command(&self, action: &Action) -> Command {
        match action {
            Action::Edit(config) => {
                let mut command = if self.root {
                    Command::new(
                        env::var_os("VISUAL")
                            .or_else(|| env::var_os("EDITOR"))
                            .unwrap_or_else(|| "vi".into()),
                    )
                } else {
                    let mut command = Command::new("sudo");
                    command.args(["-e", "--"]);
                    command
                };
                command.arg(config);
                command
            }
            Action::Build(plan, configuration, flake) => {
                let mut command = self.privileged(&self.nixith);
                command.arg(plan.mode.command());
                if !flake {
                    command.arg("--file").arg(configuration);
                }
                for path in &plan.only {
                    command.arg("--only").arg(path);
                }
                command
            }
            Action::Change {
                plan,
                fingerprint,
                settings,
                ..
            } => {
                let mut command = self.privileged(&self.control);
                command
                    .args(["apply-settings", fingerprint, settings, plan.mode.command()])
                    .args(&plan.only);
                command
            }
            Action::Generation(mode, generation) => {
                let mut command = self.privileged(&self.control);
                command
                    .arg(mode)
                    .arg(generation.number.to_string())
                    .arg(&generation.target);
                command
            }
            Action::Service(mode, unit) => {
                let mut command = self.privileged("/run/current-system/sw/bin/systemctl".as_ref());
                command.args([mode, "--", unit]);
                command
            }
            Action::GarbageCollect => {
                let mut command = self.privileged(&self.nix_store);
                command.arg("--gc");
                command
            }
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BuildMode {
    Switch,
    Test,
    Boot,
    Check,
}

impl BuildMode {
    pub fn command(self) -> &'static str {
        match self {
            Self::Switch => "switch",
            Self::Test => "test",
            Self::Boot => "boot",
            Self::Check => "dry-build",
        }
    }

    fn description(self) -> &'static str {
        match self {
            Self::Switch => "Switch now and select for the next boot.",
            Self::Test => "Activate for this session.",
            Self::Boot => "Select for the next boot.",
            Self::Check => "Evaluate and preview what Nix would build.",
        }
    }
}

#[derive(Debug)]
pub struct BuildPlan {
    pub mode: BuildMode,
    pub only: Vec<String>,
}

impl BuildPlan {
    fn scope(&self) -> String {
        if self.only.is_empty() {
            "Full rebuild".into()
        } else {
            format!("--only {}", self.only.join(", "))
        }
    }
}

#[derive(Debug)]
pub enum Action {
    Edit(PathBuf),
    Build(BuildPlan, PathBuf, bool),
    Change {
        plan: BuildPlan,
        fingerprint: String,
        settings: String,
        label: String,
        partial: Option<String>,
    },
    Generation(&'static str, Generation),
    Service(&'static str, String),
    GarbageCollect,
}

impl Action {
    pub fn can_toggle_mode(&self) -> bool {
        matches!(self, Self::Build(plan, ..) | Self::Change { plan, .. } if plan.mode != BuildMode::Check)
    }

    pub fn toggle_mode(&mut self) {
        if let Self::Build(plan, ..) | Self::Change { plan, .. } = self {
            plan.mode = match plan.mode {
                BuildMode::Switch => BuildMode::Test,
                BuildMode::Test => BuildMode::Boot,
                BuildMode::Boot => BuildMode::Switch,
                BuildMode::Check => BuildMode::Check,
            };
        }
    }

    pub fn can_toggle_scope(&self) -> bool {
        matches!(
            self,
            Self::Change {
                partial: Some(_),
                ..
            }
        )
    }

    pub fn toggle_scope(&mut self) {
        if let Self::Change {
            plan,
            partial: Some(path),
            ..
        } = self
        {
            if plan.only.is_empty() {
                plan.only.push(path.clone());
            } else {
                plan.only.clear();
            }
        }
    }

    pub fn title(&self) -> String {
        match self {
            Self::Edit(path) => format!("Edit {}", path.display()),
            Self::Build(plan, ..) => format!("Build configuration · {}", plan.mode.command()),
            Self::Change { label, .. } => label.clone(),
            Self::Generation(mode, generation) => {
                format!("{mode} generation {}", generation.number)
            }
            Self::Service(mode, unit) => format!("{mode} {unit}"),
            Self::GarbageCollect => "Collect Nix store garbage".into(),
        }
    }

    pub fn detail(&self, root: bool) -> String {
        match self {
            Self::Edit(_) if root => "Open the file in your terminal editor as root.".into(),
            Self::Edit(_) => "Open the file with sudoedit and your terminal editor.".into(),
            Self::Build(plan, path, _) => format!("{}\n{}\n{}", path.display(), plan.scope(), plan.mode.description()),
            Self::Change { plan, .. } => format!(
                "{}\nSave the configuration after a successful build.\n{}",
                plan.scope(),
                plan.mode.description(),
            ),
            Self::Generation(mode, generation) => {
                let effect = match *mode {
                    "test" => "Activate for this session.",
                    "boot" => "Select for the next boot.",
                    "switch" => "Activate now and select for the next boot.",
                    _ => "Remove this saved generation from the profile. A later garbage collection can reclaim its unreferenced paths.",
                };
                format!("Generation {} · {}\n{}\n\n{effect}", generation.number, generation.version, generation.target)
            }
            Self::Service(_, unit) => format!("Apply the action to the system service {unit}."),
            Self::GarbageCollect => "Delete unreachable store paths. Saved generations and other garbage-collector roots are kept.".into(),
        }
    }
}

fn capture(command: &mut Command) -> Result<String, String> {
    let output = command
        .env("NO_COLOR", "1")
        .env("SYSTEMD_COLORS", "0")
        .env("LC_ALL", "C.UTF-8")
        .stdin(Stdio::null())
        .output()
        .map_err(|error| error.to_string())?;
    fn clean(bytes: &[u8]) -> String {
        String::from_utf8_lossy(bytes)
            .chars()
            .filter_map(|ch| match ch {
                '\n' | '\t' => Some(ch),
                ch if ch.is_control() => None,
                ch => Some(ch),
            })
            .collect()
    }
    let mut text = clean(&output.stdout);
    if output.status.success() {
        Ok(text)
    } else {
        if !text.is_empty() && !text.ends_with('\n') {
            text.push('\n');
        }
        text.push_str(&clean(&output.stderr));
        if text.is_empty() {
            text = format!("Command exited with {}", output.status);
        }
        Err(text)
    }
}
