// Plan a generation switch from one manager snapshot. The shell still owns
// activation, rollback and the order of effects. No action is performed here.
use super::{err, kill, Result};
use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::io::{self, Read};
use std::path::Path;

fn rows(text: &str, count: usize) -> Result<BTreeMap<&str, Vec<&str>>> {
    let mut result = BTreeMap::new();
    for line in text.lines() {
        let f: Vec<_> = line.split('\t').collect();
        if f.len() != count || f[0].is_empty() || result.insert(f[0], f).is_some() {
            return Err("invalid service database".into());
        }
    }
    Ok(result)
}
fn bits(flags: &[bool]) -> usize {
    flags.iter().fold(0, |i, &flag| i * 2 + flag as usize)
}
fn active(state: &Path, unit: &str, atom: &str) -> bool {
    if let Ok(status) = fs::read_to_string(state.join(".sv").join(atom)) {
        let cols: Vec<_> = status.split_whitespace().collect();
        if cols.len() < 5 || cols[0] != "1" {
            return false;
        }
        return cols[4]
            .parse::<i32>()
            .is_ok_and(|pid| pid > 1 && unsafe { kill(pid, 0) } == 0);
    }
    unit.ends_with(".target")
        || unit.ends_with(".device")
        || fs::read_to_string(state.join(unit).join("state")).is_ok_and(|s| s.trim() == "active")
}
pub fn plan(old: &Path, new: &Path, state: &Path) -> Result<()> {
    let rules = fs::read(new.join("ninit/changes")).map_err(err)?;
    if rules.len() != 264
        || rules[..256].iter().any(|&v| v > 8)
        || rules[256..].iter().any(|&v| v > 1)
    {
        return Err("invalid Rattle switch table".into());
    }
    let before = fs::read_to_string(old.join("switch.tsv")).map_err(err)?;
    let after = fs::read_to_string(new.join("switch.tsv")).map_err(err)?;
    let index = fs::read_to_string(new.join("index.tsv")).map_err(err)?;
    let names = fs::read_to_string(old.join("names.tsv")).map_err(err)?;
    let incoming = fs::read_to_string(new.join("names.tsv")).map_err(err)?;
    let (a, b, units) = (rows(&before, 6)?, rows(&after, 6)?, rows(&index, 8)?);
    let old_names = rows(&names, 2)?;
    let new_names = rows(&incoming, 2)?;
    let mut listing = String::new();
    io::stdin().read_to_string(&mut listing).map_err(err)?;
    let up: HashSet<_> = listing
        .lines()
        .filter(|s| s.as_bytes().get(2) == Some(&b'+'))
        .filter_map(|s| s.split_once("] ").map(|(_, n)| n))
        .collect();
    if up.is_empty() {
        return Err("empty ninit snapshot".into());
    }
    let actions = [
        "",
        "same",
        "rerun",
        "idle",
        "reload",
        "keep",
        "stop-start",
        "restart",
        "stop",
    ];
    for (name, row) in a {
        let next = b.get(name);
        let same = next.is_some_and(|r| r[1] == row[1]);
        let once = !same
            && next.is_some()
            && units.get(name).is_some_and(|u| {
                u[1] == "service"
                    && u[2] == "oneshot"
                    && u[4] == "1"
                    && !fs::read_to_string(new.join("unit-data").join(name))
                        .unwrap_or_default()
                        .lines()
                        .any(|l| l == "U_REMAIN=1")
            });
        let atom = row[5].split_whitespace().next().unwrap_or("");
        let running = !same
            && !once
            && old_names.get(atom).is_some_and(|n| up.contains(n[1]))
            && active(state, name, atom);
        let flags = bits(&[
            next.is_some(),
            same,
            once,
            running,
            name.ends_with(".target") || name.ends_with(".device"),
            next.is_some_and(|r| r[3] == "1"),
            next.is_some_and(|r| r[2] == "1"),
            next.is_some_and(|r| r[4] == "1"),
        ]);
        let action = actions[rules[flags] as usize];
        if !action.is_empty() {
            println!("{action}\t{name}");
        }
    }
    for (name, u) in units {
        if u[4] != "1" {
            continue;
        }
        let mut missing = false;
        for atom in u[6].split_whitespace() {
            if !new_names.get(atom).is_some_and(|n| up.contains(n[1])) {
                missing = true;
                println!("atom\t{atom}");
            }
        }
        if rules[256 + bits(&[true, missing, matches!(u[1], "target" | "device")])] == 1 {
            println!("start\t{name}");
        }
    }
    Ok(())
}
