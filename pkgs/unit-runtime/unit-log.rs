// Fast path for NixithOS system loggers with the default s6-log script.
// Keep the original launcher for console forwarding and user scope.
use std::env;
use std::fs;
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{self, Command};

fn main() {
    let args: Vec<_> = env::args_os().skip(1).collect();
    if args.len() < 2 || args[0] != "log" {
        eprintln!("usage: unit-log log NAME [standalone]");
        process::exit(100);
    }
    let name = &args[1];
    if name.is_empty() || name == "." || name == ".." || name.as_encoded_bytes().contains(&b'/') {
        eprintln!("unit-log: invalid service name");
        process::exit(100);
    }
    if env::var_os("UNIT_SCOPE").as_deref() == Some("user".as_ref())
        || Path::new(env!("CONSOLE_LOG")).try_exists().unwrap_or(true)
    {
        let err = Command::new(env!("UNIT_RUNTIME")).args(&args).exec();
        eprintln!("unit-log: fallback failed: {err}");
        process::exit(111);
    }
    let dir = Path::new(env!("LOG_DIR")).join(name);
    if let Err(err) = fs::create_dir_all(&dir) {
        eprintln!("unit-log: {}: {err}", dir.display());
        process::exit(111);
    }
    let mut log = Command::new(env!("S6_LOG"));
    if !args.get(2).is_some_and(|s| s == "standalone") {
        log.arg("-d3");
    }
    let err = log
        .args(["-b", "--", "n10", "s1000000", "T"])
        .arg(dir)
        .exec();
    eprintln!("unit-log: s6-log: {err}");
    process::exit(111);
}
