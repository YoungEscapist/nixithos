// Common, unambiguous reads for the systemctl shim. Any transition, template,
// alias, unsupported flag or missing status falls back to the full shim.
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;

extern "C" {
    fn kill(pid: i32, sig: i32) -> i32;
}

// Shared wire format for ninitctl and the standalone systemctl client.
pub(super) fn exchange(
    socket: &str,
    op: &str,
    flags: [i32; 3],
    name: &str,
) -> Result<String, String> {
    let mut stream = UnixStream::connect(socket).map_err(|e| e.to_string())?;
    writeln!(stream, "{op} {} {} {} {name}", flags[0], flags[1], flags[2])
        .map_err(|e| e.to_string())?;
    let mut response = String::new();
    stream
        .read_to_string(&mut response)
        .map_err(|e| e.to_string())?;
    if let Some(text) = response.strip_suffix("+OK\n") {
        Ok(text.to_owned())
    } else {
        Err(response.trim().to_owned())
    }
}

enum Query<'a> {
    Active { failed: bool, quiet: bool },
    Show { property: &'a str, value_only: bool },
}

fn parse<'a>(words: &[&'a str]) -> Option<(Query<'a>, &'a str)> {
    let words = words.strip_prefix(&["--no-pager"]).unwrap_or(words);
    let (property, value_only, name) = match words {
        ["is-active" | "is-failed", n] => {
            return Some((
                Query::Active {
                    failed: words[0] == "is-failed",
                    quiet: false,
                },
                n,
            ))
        }
        ["--quiet" | "-q", v, n] | [v, "--quiet" | "-q", n]
            if matches!(*v, "is-active" | "is-failed") =>
        {
            return Some((
                Query::Active {
                    failed: *v == "is-failed",
                    quiet: true,
                },
                n,
            ))
        }
        ["show", "-p" | "--property", p, "--value", n] | ["show", "-P", p, n] => (*p, true, *n),
        ["show", "-p" | "--property", p, n] | ["show", n, "-p" | "--property", p] => {
            (*p, false, *n)
        }
        ["show", n, arg] => (arg.strip_prefix("--property=")?, false, *n),
        _ => return None,
    };
    if !matches!(
        property,
        "ActiveState" | "SubState" | "MainPID" | "ExecMainPID"
    ) {
        return None;
    }
    Some((
        Query::Show {
            property,
            value_only,
        },
        name,
    ))
}

pub fn query(root: &Path, args: &[String]) -> Option<i32> {
    if root.join(".switching").exists() {
        return None;
    }
    let words: Vec<_> = args.iter().map(String::as_str).collect();
    let (query, name) = parse(&words)?;
    if name.is_empty()
        || name.starts_with('-')
        || name.contains(['/', '@'])
        || name.contains(char::is_whitespace)
    {
        return None;
    }
    let unit = if name.contains('.') {
        name.to_string()
    } else {
        format!("{name}.service")
    };
    let index = fs::read_to_string(root.join(".db/index.tsv")).ok()?;
    let row = index
        .lines()
        .find(|line| line.split_once('\t').is_some_and(|(n, _)| n == unit))?;
    let f: Vec<_> = row.split('\t').collect();
    if f.len() != 8 {
        return None;
    }
    let want_pid = matches!(
        query,
        Query::Show {
            property: "MainPID" | "ExecMainPID",
            ..
        }
    );
    let mut pid = 0;
    let sub = match f[1] {
        // A journal entry can survive a stop. Ask PID 1 for the live state,
        // using the same control protocol as older ninit generations.
        "target" if f[5] == unit && !name.contains([':', '\\']) => {
            let status = exchange("/run/ninitctl", "status", [0; 3], &unit).ok()?;
            if !status.lines().any(|line| line == "    State: started") {
                return None;
            }
            "active"
        }
        "service" if f[2] == "oneshot" => {
            // Only completed RemainAfterExit jobs are stable. A skipped job,
            // transition or timer-triggered job still needs the full shim.
            let state = root.join(&unit);
            if fs::read_to_string(state.join("state")).ok()?.trim() != "active"
                || fs::read_to_string(state.join("result")).ok()?.trim() != "exited"
            {
                return None;
            }
            "exited"
        }
        "service" => {
            let state = root.join(&unit);
            if fs::read_to_string(state.join("state")).ok()?.trim() != "active" {
                return None;
            }
            let status = fs::read_to_string(root.join(".sv").join(f[5])).ok()?;
            let cols: Vec<_> = status.split_whitespace().collect();
            let ["1", _, child, _, supervisor, "run"] = cols.as_slice() else {
                return None;
            };
            let sv = supervisor.parse::<i32>().ok()?;
            if sv <= 1 || unsafe { kill(sv, 0) } != 0 {
                return None;
            }
            if want_pid {
                let main = fs::read_to_string(state.join("mainpid")).unwrap_or_default();
                pid = if main.trim().is_empty() {
                    *child
                } else {
                    main.trim()
                }
                .parse::<u32>()
                .ok()?;
            }
            "running"
        }
        _ => return None,
    };
    match query {
        Query::Active { failed, quiet } => {
            if !quiet {
                println!("active");
            }
            Some(i32::from(failed))
        }
        Query::Show {
            property,
            value_only,
        } => {
            let prefix = if value_only {
                String::new()
            } else {
                format!("{property}=")
            };
            match property {
                "ActiveState" => println!("{prefix}active"),
                "SubState" => println!("{prefix}{sub}"),
                _ => println!("{prefix}{pid}"),
            }
            Some(0)
        }
    }
}
