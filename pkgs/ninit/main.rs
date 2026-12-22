// NixithOS ninit. Plan validation, dependency transactions and child ownership
// live here. unit-supervise still implements per-unit finish and restart policy.
mod journal;
mod query;
mod switch;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, OpenOptions, Permissions};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{self, Command, Stdio};
use std::time::{Duration, Instant};

unsafe extern "C" {
    fn ni_signals() -> i32;
    fn ni_signal(fd: i32) -> i32;
    fn ni_child(notify: i32) -> i32;
    fn ni_reap(ok: *mut i32) -> i32;
    fn ni_epoll() -> i32;
    fn ni_add(ep: i32, fd: i32) -> i32;
    fn ni_next(ep: i32, timeout: i32) -> i32;
    fn ni_power(mode: i32) -> i32;
    fn kill(pid: i32, sig: i32) -> i32;
}
type Result<T> = std::result::Result<T, String>;
fn err(e: impl std::fmt::Display) -> String {
    e.to_string()
}
fn checked(n: i32) -> Result<i32> {
    if n < 0 {
        Err(err(io::Error::last_os_error()))
    } else {
        Ok(n)
    }
}
fn signal(pid: i32, sig: i32) {
    // Only signal children whose exit has not been consumed by waitpid.
    if pid > 1 {
        unsafe {
            kill(pid, sig);
        }
    }
}
fn deadline(ms: u64) -> Option<Instant> {
    if ms == 0 {
        None
    } else {
        Instant::now().checked_add(Duration::from_millis(ms))
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum State {
    Down,
    Waiting,
    Starting,
    Up,
    Stopping,
}
use State::*;

#[derive(Default)]
struct Running {
    pid: i32,
    logger: i32,
    ready: Option<UnixStream>,
    until: Option<Instant>,
    restart: bool,
    failed: bool,
    timed_out: bool,
}
struct Job {
    name: String,
    rank: u32,
    kind: String,
    notify: bool,
    cwd: String,
    log: String,
    start_ms: u64,
    stop_ms: u64,
    deps: Vec<(u8, usize)>,
    up: Vec<String>,
    down: Vec<String>,
    logger: Vec<String>,
    state: State,
    run: Running,
}
struct Plan {
    jobs: Vec<Job>,
    ids: HashMap<String, usize>,
    dispatch: Vec<u8>,
}
impl Plan {
    fn read(path: &Path) -> Result<Self> {
        let data = fs::read_to_string(path.join("plan")).map_err(err)?;
        let mut lines = data.lines();
        if lines.next() != Some("ninit-1") {
            return Err("unsupported ninit plan".into());
        }
        let mut jobs: Vec<Job> = Vec::new();
        let mut ids: HashMap<String, usize> = HashMap::new();
        for line in lines {
            let f: Vec<_> = line.split('\0').collect();
            if f.len() < 11
                || f[0].is_empty()
                || f[0].contains(char::is_whitespace)
                || !matches!(f[2], "process" | "scripted" | "internal" | "target")
                || !matches!(f[3], "0" | "1")
            {
                return Err("malformed record".into());
            }
            let rank: u32 = f[1].parse().map_err(err)?;
            let mut deps = vec![];
            for edge in f[7].split_whitespace() {
                let kind = edge.as_bytes()[0];
                if !matches!(kind, b'+' | b'?' | b'>') {
                    return Err("invalid dependency".into());
                }
                let id = *ids
                    .get(&edge[1..])
                    .ok_or_else(|| format!("missing or unordered {edge}"))?;
                if jobs[id].rank >= rank {
                    return Err("invalid ordering".into());
                }
                deps.push((kind, id));
            }
            let up: usize = f[9].parse().map_err(err)?;
            let down: usize = f[10].parse().map_err(err)?;
            if up > f.len() - 11 || down > f.len() - 11 - up || (f[2] != "internal" && up == 0) {
                return Err("invalid command".into());
            }
            let argv = |s: &[&str]| s.iter().map(|w| w.to_string()).collect();
            let job = Job {
                name: f[0].into(),
                rank,
                kind: f[2].into(),
                notify: f[3] == "1",
                cwd: f[4].into(),
                log: f[5].into(),
                start_ms: f[6].parse().map_err(err)?,
                deps,
                stop_ms: f[8].parse().map_err(err)?,
                up: argv(&f[11..11 + up]),
                down: argv(&f[11 + up..11 + up + down]),
                logger: argv(&f[11 + up + down..]),
                state: Down,
                run: Running::default(),
            };
            if job.logger.first().is_some_and(|s| s == "@shared") && job.logger.len() != 5 {
                return Err("invalid journal arguments".into());
            }
            if job.kind == "target"
                && (job.up.len() != 2 || !job.up[0].ends_with(".target") || job.up[0].contains('/'))
            {
                return Err("invalid target".into());
            }
            if ids.insert(job.name.clone(), jobs.len()).is_some() {
                return Err("duplicate job".into());
            }
            jobs.push(job);
        }
        let dispatch = fs::read(path.join("dispatch")).map_err(err)?;
        if dispatch != b"00001202" || !ids.contains_key("boot") {
            return Err("invalid dispatch table or no boot job".into());
        }
        Ok(Self {
            jobs,
            ids,
            dispatch,
        })
    }
    fn reload(&mut self, path: &Path) -> Result<()> {
        let mut next = Self::read(path)?;
        for j in &self.jobs {
            if j.state == Down {
                continue;
            }
            let Some(&id) = next.ids.get(&j.name) else {
                return Err(format!("stop {} before removal", j.name));
            };
            if next.jobs[id].kind != j.kind {
                return Err(format!("stop {} before changing type", j.name));
            }
        }
        for j in &mut self.jobs {
            if let Some(&i) = next.ids.get(&j.name) {
                next.jobs[i].state = j.state;
                next.jobs[i].run = std::mem::take(&mut j.run);
            }
        }
        *self = next;
        Ok(())
    }
    fn start(&mut self, id: usize) {
        let mut stack = vec![id];
        while let Some(i) = stack.pop() {
            let j = &mut self.jobs[i];
            if j.state == Stopping {
                j.run.restart = true;
                continue;
            }
            if j.state != Down {
                continue;
            }
            j.state = Waiting;
            j.run.failed = false;
            for &(k, d) in &j.deps {
                if k != b'>' {
                    stack.push(d);
                }
            }
        }
    }
    fn stop(&mut self, id: usize, restart: bool) {
        let mut set = HashSet::from([id]);
        for (i, j) in self.jobs.iter().enumerate() {
            if j.state != Down && j.deps.iter().any(|(k, d)| *k == b'+' && set.contains(d)) {
                set.insert(i);
            }
        }
        for i in set {
            let j = &mut self.jobs[i];
            j.run.restart = restart;
            if j.state == Waiting {
                j.state = Down;
            }
            if matches!(j.state, Up | Starting) {
                j.state = Stopping;
                j.run.ready = None;
                j.run.until = None;
            }
        }
    }
}
fn spawn(cmd: &mut Command, ready: i32) -> io::Result<i32> {
    // The pre-exec hook contains only async-signal-safe syscalls.
    unsafe {
        cmd.pre_exec(move || {
            if ni_child(ready) < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        });
    }
    Ok(cmd.spawn()?.id() as i32)
}

impl Job {
    fn launch(&mut self, ep: i32, down: bool) -> io::Result<()> {
        let words = if down { &self.down } else { &self.up };
        let mut cmd = Command::new(&words[0]);
        cmd.args(&words[1..])
            .current_dir(&self.cwd)
            .stdin(Stdio::null());
        let shared = !down && self.logger.first().is_some_and(|s| s == "@shared");
        let logger = if shared {
            &self.logger[1..]
        } else {
            &self.logger[..]
        };
        let pipe = if shared {
            journal::connect(&logger[2]).ok()
        } else {
            None
        };
        if let Some(fd) = pipe {
            cmd.stdout(fd.try_clone()?).stderr(fd);
        } else if !down && !logger.is_empty() {
            let (r, w) = io::pipe()?;
            let mut sink = Command::new(&logger[0]);
            sink.args(&logger[1..]).stdin(r);
            cmd.stdout(w.try_clone()?).stderr(w);
            self.run.logger = spawn(&mut sink, -1)?;
        } else if !self.log.is_empty() {
            let file = OpenOptions::new()
                .create(true)
                .append(true)
                .open(&self.log)?;
            cmd.stdout(file.try_clone()?).stderr(file);
        }
        let mut writer = None;
        if !down && self.notify {
            let (r, w) = UnixStream::pair()?;
            r.set_nonblocking(true)?;
            if unsafe { ni_add(ep, r.as_raw_fd()) } < 0 {
                return Err(io::Error::last_os_error());
            }
            self.run.ready = Some(r);
            writer = Some(w);
            cmd.env("UNIT_SV_READY_FD", "3");
        }
        self.run.pid = spawn(&mut cmd, writer.as_ref().map_or(-1, AsRawFd::as_raw_fd))?;
        self.run.until = deadline(if down { self.stop_ms } else { self.start_ms });
        if !down {
            self.state = Starting;
            if self.kind == "process" && !self.notify {
                self.mark_up();
            }
        }
        Ok(())
    }
    fn mark_up(&mut self) {
        self.run.ready = None;
        self.run.until = None;
        self.state = Up;
    }
    fn finish(&mut self, failed: bool) {
        // s6-log owns the log directory lock until it has drained the pipe.
        // Do not acknowledge stop or launch a replacement while it holds it.
        if self.run.logger > 0 {
            self.run.failed = failed;
            self.run.ready = None;
            self.run.until = deadline(3000);
            self.state = Stopping;
            return;
        }
        let restart = self.run.restart;
        self.run = Running {
            failed,
            restart,
            ..Running::default()
        };
        self.state = Down;
    }
    fn terminate(&mut self) {
        self.run.ready = None;
        self.state = Stopping;
        if self.run.pid > 0 {
            signal(self.run.pid, 15);
            self.run.until = deadline(if self.stop_ms == 0 {
                90000
            } else {
                self.stop_ms
            });
        } else if self.down.is_empty() {
            self.finish(false);
        }
        // Scripted stop commands are launched by the scheduler.
    }
}

impl Plan {
    fn schedule(&mut self, ep: i32) {
        // Stable reverse order for shutdown. Only dependents being stopped
        // block their predecessors. Independent stops can progress together.
        let mut blocked = HashSet::new();
        for i in (0..self.jobs.len()).rev() {
            let j = &mut self.jobs[i];
            if j.state != Stopping {
                continue;
            }
            if !blocked.contains(&i) && j.run.until.is_none() {
                if j.run.pid == 0 && !j.down.is_empty() {
                    if let Err(e) = j.launch(ep, true) {
                        eprintln!("ninit: stop {}: {e}", j.name);
                        j.finish(true);
                    } else if j.run.until.is_none() {
                        j.run.until = deadline(90000);
                    }
                } else {
                    j.terminate();
                }
            }
            if j.state == Stopping {
                blocked.extend(j.deps.iter().map(|(_, d)| *d));
            }
        }
        let restart: Vec<_> = self
            .jobs
            .iter()
            .enumerate()
            .filter(|(_, j)| j.state == Down && j.run.restart)
            .map(|(i, _)| i)
            .collect();
        for i in restart {
            self.jobs[i].run.restart = false;
            self.start(i);
        }
        for i in 0..self.jobs.len() {
            if self.jobs[i].state != Waiting {
                continue;
            }
            let mut failed = false;
            let mut pending = false;
            for &(kind, id) in &self.jobs[i].deps {
                let j = &self.jobs[id];
                pending |= matches!(j.state, Starting | Waiting | Stopping) || j.run.restart;
                failed |= kind == b'+' && j.state == Down && !j.run.restart;
            }
            let j = &mut self.jobs[i];
            match self.dispatch[4 + 2 * (pending as usize) + failed as usize] {
                b'2' => {
                    eprintln!("ninit: {}: required dependency failed", j.name);
                    j.finish(true);
                }
                b'1' if j.kind == "internal" => j.mark_up(),
                b'1' if j.kind == "target" => {
                    if let Err(e) = journal::target(&j.up[0], &j.up[1]) {
                        eprintln!("ninit: cannot journal {}: {e}", j.name);
                    }
                    j.mark_up();
                }
                b'1' => {
                    if let Err(e) = j.launch(ep, false) {
                        eprintln!("ninit: {}: {e}", j.name);
                        j.finish(true);
                    }
                }
                _ => {}
            }
        }
    }
    fn reap(&mut self) {
        let mut success = 0;
        loop {
            let pid = unsafe { ni_reap(&mut success) };
            if pid <= 0 {
                break;
            }
            for j in &mut self.jobs {
                if j.run.logger == pid {
                    j.run.logger = 0;
                    if j.state == Stopping && j.run.pid == 0 {
                        j.finish(j.run.failed);
                    } else if matches!(j.state, Up | Starting) {
                        eprintln!("ninit: {} lost its logger", j.name);
                        // A broken logging command must not cause a fork loop.
                        j.run.timed_out = true;
                        j.terminate();
                    }
                    break;
                }
                if j.run.pid != pid {
                    continue;
                }
                j.run.pid = 0;
                if j.state == Starting && j.kind == "scripted" && success != 0 && !j.run.timed_out {
                    j.mark_up();
                } else {
                    let failed = j.state != Stopping || j.run.timed_out;
                    if failed {
                        eprintln!("ninit: {} failed", j.name);
                    }
                    j.finish(failed);
                }
                break;
            }
        }
    }
    fn notify(&mut self, fd: i32) {
        for j in &mut self.jobs {
            if let Some(r) = &mut j.run.ready {
                if r.as_raw_fd() != fd {
                    continue;
                }
                let mut buf = [0; 128];
                match r.read(&mut buf) {
                    Ok(n) if n > 0 => j.mark_up(),
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => (),
                    _ => {
                        j.run.timed_out = true;
                        j.terminate();
                    }
                }
                break;
            }
        }
    }
    fn timeout(&mut self) -> i32 {
        let mut delay = i32::MAX;
        for j in &mut self.jobs {
            if let Some(t) = j.run.until {
                if Instant::now() >= t {
                    if j.run.pid == 0 && j.run.logger > 0 {
                        signal(j.run.logger, 9);
                    } else if j.run.timed_out || j.state == Stopping {
                        signal(j.run.pid, 9);
                    } else {
                        signal(j.run.pid, 2);
                    }
                    j.run.ready = None;
                    j.run.timed_out = true;
                    j.run.until = deadline(10000);
                }
                delay = delay.min(
                    (t.saturating_duration_since(Instant::now()).as_millis() + 1)
                        .min(i32::MAX as u128) as i32,
                );
            }
        }
        if delay == i32::MAX {
            -1
        } else {
            delay
        }
    }
    fn summary(&self) -> String {
        let mut s = String::new();
        for j in &self.jobs {
            s.push_str(match j.state {
                Up => "[{+}     ] ",
                Starting | Waiting => "[{ }<<   ] ",
                Stopping => "[{ }  >> ] ",
                Down => "[     {-}] ",
            });
            s.push_str(&j.name);
            s.push('\n');
        }
        s
    }
}

struct Pending {
    name: String,
    start: bool,
    client: UnixStream,
}
fn reply(mut client: UnixStream, text: &str) {
    // A disconnected controller must never block PID 1.
    let _ = client.write_all(text.as_bytes());
}
fn request(
    plan: &mut Plan,
    path: &Path,
    line: &str,
    clients: &mut Vec<Pending>,
    client: UnixStream,
    shutdown: &mut i32,
) {
    let mut args = line.split_whitespace();
    let op = args.next().unwrap_or("");
    let nowait = args.next() == Some("1");
    let _force = args.next();
    let ignore = args.next() == Some("1");
    let name = args.next().unwrap_or("");
    match op {
        "list" => return reply(client, &(plan.summary() + "+OK\n")),
        "rescan" => {
            return match plan.reload(path) {
                Ok(()) => reply(client, "+OK\n"),
                Err(e) => reply(client, &format!("-ERR {e}\n")),
            }
        }
        "poweroff" | "reboot" | "halt" => {
            *shutdown = match op {
                "reboot" => 2,
                "halt" => 3,
                _ => 1,
            };
            return reply(client, "+OK\n");
        }
        _ => {}
    }
    let Some(&id) = plan.ids.get(name) else {
        return reply(
            client,
            if ignore && op == "stop" {
                "+OK\n"
            } else {
                "-ERR unknown service\n"
            },
        );
    };
    let j = &plan.jobs[id];
    match op {
        "status" => {
            let state = match j.state {
                Waiting | Starting => "starting",
                Up => "started",
                Stopping => "stopping",
                Down => "stopped",
            };
            let why = if j.run.failed {
                "    Stopped because: failed\n"
            } else {
                ""
            };
            return reply(
                client,
                &format!(
                    "Service: {name}\n    State: {state}\n    Type: {}\n{why}+OK\n",
                    j.kind
                ),
            );
        }
        "start" => plan.start(id),
        "restart" => plan.stop(id, true),
        "stop" => {
            if !ignore && j.state == Down {
                return reply(client, "-ERR already stopped\n");
            }
            plan.stop(id, false);
        }
        _ => return reply(client, "-ERR unsupported command\n"),
    }
    if nowait {
        reply(client, "+OK\n");
    } else {
        clients.push(Pending {
            name: name.into(),
            start: op != "stop",
            client,
        });
    }
}
fn serve(path: &Path, socket: &Path, finalizer: Option<&str>) -> Result<i32> {
    let mut plan = Plan::read(path)?;
    let ep = checked(unsafe { ni_epoll() })?;
    let signals = checked(unsafe { ni_signals() })?;
    let listener = UnixListener::bind(socket).map_err(err)?;
    fs::set_permissions(socket, Permissions::from_mode(0o600)).map_err(err)?;
    listener.set_nonblocking(true).map_err(err)?;
    checked(unsafe { ni_add(ep, signals) })?;
    checked(unsafe { ni_add(ep, listener.as_raw_fd()) })?;
    let mut requests: HashMap<i32, (UnixStream, Vec<u8>, Instant)> = HashMap::new();
    let mut pending: Vec<Pending> = Vec::new();
    let mut shutdown = 0;
    let mut limit = None;
    plan.start(plan.ids["boot"]);
    loop {
        if shutdown != 0 && limit.is_none() {
            limit = deadline(120000);
            for j in &mut plan.jobs {
                j.run.restart = false;
                if j.state == Waiting {
                    j.state = Down;
                }
                if matches!(j.state, Up | Starting) {
                    j.state = Stopping;
                    j.run.ready = None;
                    j.run.until = None;
                }
            }
        }
        plan.schedule(ep);
        let mut i = 0;
        while i < pending.len() {
            let p = &pending[i];
            let j = plan.ids.get(&p.name).map(|id| &plan.jobs[*id]);
            let state = j.map_or(Down, |j| j.state);
            if matches!(state, Up | Down) && !j.is_some_and(|j| j.run.restart) {
                let p = pending.swap_remove(i);
                reply(
                    p.client,
                    if p.start == (state == Up) {
                        "+OK\n"
                    } else {
                        "-ERR job failed or cancelled\n"
                    },
                );
            } else {
                i += 1;
            }
        }
        if let Some(end) = limit {
            if plan.jobs.iter().all(|j| j.state == Down) || Instant::now() >= end {
                break;
            }
        }
        requests.retain(|_, (_, _, at)| at.elapsed() < Duration::from_secs(3));
        let mut timeout = plan.timeout();
        if shutdown != 0 || !requests.is_empty() {
            timeout = if timeout < 0 { 500 } else { timeout.min(500) };
        }
        let fd = unsafe { ni_next(ep, timeout) };
        if fd == -2 {
            return Err(err(io::Error::last_os_error()));
        }
        if fd < 0 {
            continue;
        }
        if fd == signals {
            loop {
                match unsafe { ni_signal(signals) } {
                    0 => break,
                    17 => plan.reap(),
                    2 | 12 => shutdown = 2,
                    10 | 15 => shutdown = 1,
                    1 if shutdown == 0 => {
                        if let Err(e) = plan.reload(path) {
                            eprintln!("ninit: {e}");
                        }
                    }
                    _ => {}
                }
            }
        } else if fd == listener.as_raw_fd() {
            if let Ok((c, _)) = listener.accept() {
                if requests.len() + pending.len() >= 256 || c.set_nonblocking(true).is_err() {
                    continue;
                }
                let fd = c.as_raw_fd();
                if unsafe { ni_add(ep, fd) } == 0 {
                    requests.insert(fd, (c, Vec::new(), Instant::now()));
                }
            }
        } else if let Some((mut c, mut bytes, at)) = requests.remove(&fd) {
            let mut b = [0; 512];
            if let Ok(n) = c.read(&mut b) {
                bytes.extend_from_slice(&b[..n]);
                if n == 0 || bytes.len() > 4096 {
                    continue;
                }
                if bytes.contains(&b'\n') {
                    if shutdown != 0 {
                        reply(c, "-ERR shutting down\n");
                    } else if let Ok(line) = std::str::from_utf8(&bytes) {
                        request(&mut plan, path, line, &mut pending, c, &mut shutdown);
                    }
                } else {
                    requests.insert(fd, (c, bytes, at));
                }
            }
        } else {
            plan.notify(fd);
        }
    }
    let _ = fs::remove_file(socket);
    if let Some(script) = finalizer {
        let mut cmd = Command::new(script);
        cmd.arg(shutdown.to_string());
        match spawn(&mut cmd, -1) {
            Ok(pid) => {
                let mut ok = 0;
                let end = Instant::now() + Duration::from_secs(45);
                while Instant::now() < end {
                    let p = unsafe { ni_reap(&mut ok) };
                    if p == pid {
                        break;
                    }
                    if p <= 0 {
                        std::thread::sleep(Duration::from_millis(20));
                    }
                }
            }
            Err(e) => eprintln!("ninit: final cleanup: {e}"),
        }
    }
    Ok(shutdown)
}
fn control(args: &[String]) -> Result<()> {
    let mut args = args.iter();
    let mut socket = "/run/ninitctl";
    let mut flags = [0; 3];
    let mut words = vec![];
    while let Some(a) = args.next() {
        match a.as_str() {
            "-p" => socket = args.next().ok_or("missing socket")?,
            "-q" | "--quiet" => (),
            "--no-wait" => flags[0] = 1,
            "--force" | "-f" => flags[1] = 1,
            "--ignore-unstarted" => flags[2] = 1,
            _ if !a.contains(char::is_whitespace) => words.push(a.as_str()),
            _ => return Err("invalid argument".into()),
        }
    }
    if words.is_empty() || words.len() > 2 {
        return Err("usage: ninitctl COMMAND [NAME]".into());
    }
    let text = query::exchange(socket, words[0], flags, words.get(1).copied().unwrap_or(""))?;
    print!("{text}");
    Ok(())
}

fn main() {
    let args: Vec<_> = env::args().collect();
    if process::id() == 1 {
        let result = std::panic::catch_unwind(|| {
            serve(
                Path::new("/run/units/.db/ninit"),
                Path::new("/run/ninitctl"),
                args.get(1).map(String::as_str),
            )
        });
        if let Ok(Ok(mode)) = result {
            unsafe {
                ni_power(mode);
            }
        }
        eprintln!("ninit: PID 1 failure: {result:?}. Holding for recovery.");
        loop {
            let mut ok = 0;
            unsafe {
                ni_reap(&mut ok);
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
    if args.get(1).is_some_and(|s| s == "--query") {
        process::exit(query::query(Path::new("/run/units"), &args[2..]).unwrap_or(125));
    }
    let result = match &args[1..] {
        [op, old, new, state] if op == "--switch-plan" => {
            switch::plan(Path::new(old), Path::new(new), Path::new(state))
        }
        [op, root] if op == "--journal" => journal::serve(Path::new(root)),
        [op, path] if op == "--check" => Plan::read(Path::new(path)).map(|_| ()),
        [op, path, socket] if op == "--test-manager" => {
            serve(Path::new(path), Path::new(socket), None).map(|_| ())
        }
        _ => control(&args[1..]),
    };
    if let Err(e) = result {
        eprintln!("ninit: {e}");
        process::exit(1);
    }
}
