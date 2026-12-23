// Read-only listings for ninit. Build the whole result before writing a byte.
// A live switch, dynamic instances, old tables and unfamiliar input are left
// to the shell shim. The compiler already emits rows in C collation order.
use std::collections::HashSet;
use std::env;
use std::fmt::Write as _;
use std::fs;
use std::io::{self, Write as _};
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Default)]
struct Options<'a> {
    files: bool,
    all: bool,
    failed: bool,
    no_legend: bool,
    kind: &'a str,
    state: &'a str,
}

fn options(args: &[String]) -> Option<Options<'_>> {
    let mut opts = Options::default();
    let mut verb = false;
    let mut it = args.iter().map(String::as_str);
    while let Some(word) = it.next() {
        match word {
            "list-units" | "list-unit-files" if !verb => {
                opts.files = word == "list-unit-files";
                verb = true;
            }
            "--no-pager" | "--system" | "--plain" | "--full" | "-l" => (),
            "--all" | "-a" => opts.all = true,
            "--failed" => opts.failed = true,
            "--no-legend" => opts.no_legend = true,
            "--type" | "-t" => opts.kind = it.next().filter(|s| !s.starts_with('-'))?,
            "--state" => opts.state = it.next().filter(|s| !s.starts_with('-'))?,
            _ if word.starts_with("--type=") => opts.kind = &word[7..],
            _ if word.starts_with("--state=") => opts.state = &word[8..],
            _ => return None,
        }
    }
    // With no explicit verb, systemctl lists loaded units.
    Some(opts)
}

fn c_order() -> bool {
    for k in ["LC_ALL", "LC_COLLATE", "LANG"] {
        if let Some(locale) = env::var_os(k).filter(|s| !s.is_empty()) {
            return matches!(locale.to_str(), Some("C" | "POSIX" | "C.utf8" | "C.UTF-8"));
        }
    }
    true
}

fn read(path: &Path) -> Option<String> {
    match fs::read_to_string(path) {
        Ok(mut text) => {
            text.truncate(text.trim_end_matches('\n').len());
            (!text.contains(['\n', '\0'])).then_some(text)
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => Some(String::new()),
        Err(_) => None,
    }
}

fn stable(root: &Path) -> bool {
    if root.join(".switching").exists() || root.join(".booting").exists() {
        return false;
    }
    match fs::read_dir(root.join(".instances")) {
        Ok(mut entries) => entries.next().is_none(),
        Err(e) => e.kind() == io::ErrorKind::NotFound,
    }
}

// As in the shell, ignore stale supervisor snapshots and check permissions
// as the caller. An unreadable or unfamiliar record uses the general shim.
fn supervisor(root: &Path, atom: &str) -> Option<(bool, bool)> {
    extern "C" {
        fn kill(pid: i32, sig: i32) -> i32;
    }
    let text = read(&root.join(".sv").join(atom))?;
    if text.is_empty() {
        return Some((false, false));
    }
    let fields: Vec<_> = text.split_whitespace().collect();
    let [up, ready, _, _, pid, phase] = fields.as_slice() else {
        return None;
    };
    let pid = pid.parse::<i32>().ok()?;
    if pid <= 1 || !matches!(*up, "0" | "1") || !matches!(*ready, "0" | "1") {
        return None;
    }
    // A zero signal tests existence and permission without sending a signal.
    if *phase == "exit" || unsafe { kill(pid, 0) } != 0 {
        return Some((false, false));
    }
    Some((*up == "1", *ready == "1"))
}

// Only the static ninit case of unit_state_raw in systemctl.sh. Return
// None for a situation that needs the full service manager logic.
fn state<'a>(
    root: &Path,
    [name, kind, ty, _, atom, _]: [&str; 6],
    state: &str,
    result: &'a str,
) -> Option<(&'static str, &'a str)> {
    let longrun =
        matches!(kind, "timer" | "path" | "automount") || kind == "service" && ty != "oneshot";
    if longrun {
        let (up, ready) = supervisor(root, atom)?;
        if up {
            if state == "activating"
                || state.is_empty()
                    && !matches!(kind, "timer" | "path")
                    && !(kind == "automount" && ready)
            {
                return Some((
                    "activating",
                    if result.is_empty() { "start" } else { result },
                ));
            }
            let sub = if kind == "service" {
                "running"
            } else {
                "waiting"
            };
            return Some(("active", sub));
        }
        if state == "active" && result != "exited" {
            return (!ready).then_some(("deactivating", "stop-post"));
        }
    }
    match state {
        "active" => Some(("active", if result.is_empty() { "exited" } else { result })),
        "activating" => Some((
            "activating",
            if longrun && !result.is_empty() {
                result
            } else {
                "start"
            },
        )),
        "failed" => Some(("failed", if result.is_empty() { "failed" } else { result })),
        "" | "inactive" => {
            // A just-triggered service might still be starting.
            if let Some(base) = name.strip_suffix(".service").filter(|b| !b.contains('@')) {
                if let Ok(stamp) =
                    fs::metadata(Path::new("/var/lib/units/timers").join(format!("{base}.timer")))
                {
                    let end = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
                    if (end as i64).saturating_sub(stamp.mtime()) <= 3 {
                        return None;
                    }
                }
            }
            Some(("inactive", "dead"))
        }
        _ => None,
    }
}

fn listing(root: &Path, opts: Options<'_>) -> Option<String> {
    if env::var_os("opt_user_forced").is_some()
        || !stable(root)
        || !root.join(".db").is_symlink()
        || Path::new("/run/s6-rc/compiled").exists()
    {
        return None;
    }
    let db = root.join(".db").canonicalize().ok()?;
    // The full index remains authoritative across upgrades and rollbacks.
    let index = db.join("index.tsv");
    if index.is_symlink() || fs::File::open(index).is_err() {
        return None;
    }
    let file = db.join("listing.tsv");
    let ordered = c_order();
    let table = if ordered {
        fs::read_to_string(file).ok()?
    } else {
        // Use the same sort and collation as the shim, keyed only on the
        // unit name. Bash reports unusable locales that sort would silently
        // treat as C. Keep the arguments separate and ignore startup files.
        let sorted = Command::new(env!("SYSTEMCTL_BASH"))
            .args(["-p", "-c", r#"exec "$@""#, "sort", env!("SYSTEMCTL_SORT")])
            .args(["-t", "\t", "-k1,1", "-s", "--"])
            .arg(file)
            .output()
            .ok()?;
        if !sorted.status.success() || !sorted.stderr.is_empty() {
            return None;
        }
        String::from_utf8(sorted.stdout).ok()?
    };
    if table.is_empty() || !table.ends_with('\n') {
        return None;
    }
    let mut output = String::new();
    if !opts.no_legend {
        if opts.files {
            writeln!(output, "{:<44} STATE", "UNIT FILE").ok()?;
        } else {
            writeln!(
                output,
                "{:<44} {:<7} {:<10} {:<10} DESCRIPTION",
                "UNIT", "LOAD", "ACTIVE", "SUB"
            )
            .ok()?;
        }
    }
    let mut started = None;
    let mut last = "";
    for line in table.split_terminator('\n') {
        let fields: [&str; 6] = line.split('\t').collect::<Vec<_>>().try_into().ok()?;
        let [name, kind, _, boot, atom, desc] = fields;
        if kind == "alias" {
            continue;
        }
        if name == last
            || ordered && name < last
            || !name.is_ascii()
            || fields[2].is_empty()
            || matches!(name, "." | "..")
            || name.contains(['/', ' ', '*', '?', '['])
            || matches!(atom, "" | "." | "..")
            || atom.contains('/')
            || !matches!(boot, "0" | "1")
        {
            return None;
        }
        last = name;
        if !opts.kind.is_empty() && opts.kind != kind {
            continue;
        }
        if opts.files {
            let code = if boot == "1" { "enabled" } else { "static" };
            writeln!(output, "{name:<44} {code}").ok()?;
            continue;
        }
        let result;
        let (active, sub) = if matches!(kind, "target" | "device") {
            // ninitctl list uses this same request. The shell reads only
            // stdout, so a denied list has no started units.
            let up: &HashSet<String> = started.get_or_insert_with(|| {
                crate::query::exchange("/run/ninitctl", "list", [0; 3], "")
                    .unwrap_or_default()
                    .lines()
                    .filter_map(|line| line.strip_prefix("[{+}     ] ").map(str::to_owned))
                    .collect()
            });
            let dn = atom.replace('@', "＠").replace('\\', "∖").replace(':', "꞉");
            if up.contains(&dn) {
                (
                    "active",
                    if kind == "device" {
                        "plugged"
                    } else {
                        "active"
                    },
                )
            } else {
                ("inactive", "dead")
            }
        } else {
            let unit = root.join(name);
            let status = read(&unit.join("state"))?;
            result = read(&unit.join("result"))?;
            if !result.is_ascii() {
                return None;
            }
            state(root, fields, &status, &result)?
        };
        if opts.failed && active != "failed"
            || !opts.state.is_empty() && opts.state != active && opts.state != sub
            || !opts.all && !opts.failed && opts.state.is_empty() && active == "inactive"
        {
            continue;
        }
        let desc = if desc.is_empty() {
            if db.join("units").join(name).try_exists().ok()? {
                return None;
            }
            name
        } else {
            desc
        };
        writeln!(
            output,
            "{name:<44} {:<7} {active:<10} {sub:<10} {desc}",
            "loaded"
        )
        .ok()?;
    }
    (!last.is_empty() && stable(root) && root.join(".db").canonicalize().ok()? == db)
        .then_some(output)
}

pub fn query(root: &Path, args: &[String]) -> Option<i32> {
    let out = listing(root, options(args)?)?;
    Some(match io::stdout().write_all(out.as_bytes()) {
        Ok(()) => 0,
        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => 141,
        Err(_) => 1,
    })
}
