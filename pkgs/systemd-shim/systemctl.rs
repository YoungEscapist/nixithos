// The ninit systemctl entry point. Keep the general shim as an executable
// named systemctl for its recursive calls and pass every argument through
// unchanged on fallback, even when it cannot be decoded as UTF-8.
mod listing;
mod query;
use std::env;
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{self, Command};

fn main() {
    let root = Path::new("/run/units");
    if root.join(".db/ninit").is_dir() {
        let args = env::args_os().skip(1).map(|s| s.into_string());
        if let Ok(words) = args.collect::<Result<Vec<_>, _>>() {
            if let Some(result) =
                query::query(root, &words).or_else(|| listing::query(root, &words))
            {
                process::exit(result);
            }
        }
    }
    let err = Command::new(env!("SYSTEMCTL_SHELL"))
        .args(env::args_os().skip(1))
        .exec();
    eprintln!("systemctl: {err}");
    process::exit(111);
}
