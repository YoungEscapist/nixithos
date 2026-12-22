// Optional ninit journal. One stream per producer, one event loop, independent
// rotation. The first line is supplied by PID 1 before passing on the socket.
use super::{checked, err, ni_add, ni_epoll, ni_next, Result};
use std::collections::HashMap;
use std::fs::{self, File, OpenOptions, Permissions};
use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

unsafe extern "C" {
    fn ni_ready() -> i32;
    fn ni_connect(path: *const u8) -> i32;
    fn ni_stamp(buf: *mut u8, sec: i64) -> i32;
}

pub fn connect(name: &str) -> io::Result<OwnedFd> {
    let fd = unsafe { ni_connect(c"/run/ninit-journal".as_ptr().cast()) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    let mut pipe = unsafe { UnixStream::from_raw_fd(fd) };
    writeln!(pipe, "{name}")?;
    pipe.set_nonblocking(false)?;
    Ok(pipe.into())
}

struct Output {
    dir: PathBuf,
    file: File,
    size: u64,
}
impl Output {
    fn open(root: &Path, name: &str) -> io::Result<Self> {
        if matches!(name, "" | "." | "..") || name.contains('/') || name.len() > 255 {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let dir = root.join(name);
        fs::create_dir_all(&dir)?;
        if dir.is_symlink() {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        // Linux O_NOFOLLOW | O_NONBLOCK. A stray FIFO must not stall other streams.
        let file = OpenOptions::new()
            .append(true)
            .create(true)
            .mode(0o640)
            .custom_flags(0o400000 | 0o4000)
            .open(dir.join("current"))?;
        let meta = file.metadata()?;
        if !meta.is_file() {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        Ok(Self {
            dir,
            file,
            size: meta.len(),
        })
    }
    fn line(&mut self, data: &[u8]) -> io::Result<()> {
        let t = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default();
        if self.size >= 1_000_000 {
            let archive = self.dir.join(format!("@{:024x}.s", t.as_nanos()));
            fs::rename(self.dir.join("current"), archive)?;
            self.file = OpenOptions::new()
                .append(true)
                .create_new(true)
                .mode(0o640)
                .open(self.dir.join("current"))?;
            self.size = 0;
            let mut files: Vec<_> = fs::read_dir(&self.dir)?
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    let s = p.file_name().unwrap_or_default().as_encoded_bytes();
                    s.len() == 27
                        && s[0] == b'@'
                        && s[25..] == *b".s"
                        && s[1..25].iter().all(u8::is_ascii_hexdigit)
                })
                .collect();
            files.sort();
            for p in files.iter().rev().skip(10) {
                fs::remove_file(p)?;
            }
        }
        let buf = timestamp(t, data)?;
        self.file.write_all(&buf)?;
        self.size += buf.len() as u64;
        Ok(())
    }
}
struct Stream {
    socket: UnixStream,
    pending: Vec<u8>,
    output: Option<Output>,
}
impl Stream {
    fn read(&mut self, root: &Path) -> io::Result<bool> {
        let mut buf = [0; 8192];
        let n = self.socket.read(&mut buf)?;
        let mut chunk = &buf[..n];
        while !chunk.is_empty() {
            let end = chunk.iter().position(|&b| b == b'\n');
            let len = end.unwrap_or(chunk.len());
            self.pending.extend_from_slice(&chunk[..len]);
            if self.output.is_none() && self.pending.len() > 255 {
                return Err(io::ErrorKind::InvalidInput.into());
            }
            if end.is_some() || self.pending.len() >= 65536 {
                if let Some(out) = &mut self.output {
                    out.line(&self.pending)?;
                } else {
                    let name = std::str::from_utf8(&self.pending)
                        .map_err(|_| io::ErrorKind::InvalidInput)?;
                    self.output = Some(Output::open(root, name)?);
                }
                self.pending.clear();
            }
            if end.is_none() {
                break;
            }
            chunk = &chunk[len + 1..];
        }
        if n == 0 && !self.pending.is_empty() {
            if let Some(out) = &mut self.output {
                out.line(&self.pending)?;
            }
        }
        Ok(n != 0)
    }
}
pub fn serve(root: &Path) -> Result<()> {
    let path = "/run/ninit-journal";
    let ep = checked(unsafe { ni_epoll() })?;
    if let Ok(meta) = fs::symlink_metadata(path) {
        if !meta.file_type().is_socket() || UnixStream::connect(path).is_ok() {
            return Err("journal path already in use".into());
        }
        fs::remove_file(path).map_err(err)?;
    }
    let listener = UnixListener::bind(path).map_err(err)?;
    fs::set_permissions(path, Permissions::from_mode(0o600)).map_err(err)?;
    listener.set_nonblocking(true).map_err(err)?;
    checked(unsafe { ni_add(ep, listener.as_raw_fd()) })?;
    let mut streams = HashMap::new();
    // Descriptor 3 is the notification pipe from unit-supervise.
    checked(unsafe { ni_ready() })?;
    loop {
        let fd = unsafe { ni_next(ep, -1) };
        if fd == -1 {
            continue;
        }
        checked(fd)?;
        if fd == listener.as_raw_fd() {
            let Ok((socket, _)) = listener.accept() else {
                continue;
            };
            let id = socket.as_raw_fd();
            checked(unsafe { ni_add(ep, id) })?;
            streams.insert(
                id,
                Stream {
                    socket,
                    pending: Vec::new(),
                    output: None,
                },
            );
        } else if let Some(s) = streams.get_mut(&fd) {
            match s.read(root) {
                Ok(true) => (),
                result => {
                    if let Err(e) = result {
                        eprintln!("ninit-journal: {e}");
                    }
                    streams.remove(&fd);
                }
            }
        }
    }
}

fn timestamp(t: std::time::Duration, data: &[u8]) -> io::Result<Vec<u8>> {
    let mut stamp = [0; 20];
    if unsafe { ni_stamp(stamp.as_mut_ptr(), t.as_secs() as i64) } < 0 {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut buf = Vec::with_capacity(data.len() + 32);
    buf.extend_from_slice(&stamp[..19]);
    write!(buf, ".{:09}  ", t.subsec_nanos())?;
    buf.extend_from_slice(data);
    buf.push(b'\n');
    Ok(buf)
}

pub fn target(unit: &str, desc: &str) -> io::Result<()> {
    let path = Path::new("/run/units").join(unit);
    fs::create_dir_all(&path)?;
    let t = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    let msg = timestamp(t, format!("Reached target {desc}.").as_bytes())?;
    OpenOptions::new()
        .create(true)
        .append(true)
        .custom_flags(0o400000 | 0o4000)
        .open(path.join("journal"))?
        .write_all(&msg)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn journal_rotation_and_paths() -> io::Result<()> {
        let root = std::env::temp_dir().join(format!("ninit-log-test-{}", std::process::id()));
        fs::create_dir(&root)?;
        for name in ["", "..", "a/b"] {
            assert!(Output::open(&root, name).is_err());
        }
        let mut output = Output::open(&root, "probe")?;
        symlink(&output.dir, root.join("alias"))?;
        assert!(Output::open(&root, "alias").is_err());
        for _ in 0..12 {
            output.file.set_len(1_000_000)?;
            output.size = 1_000_000;
            output.line(b"rotated")?;
        }
        assert_eq!(fs::read_dir(&output.dir)?.count(), 11);
        assert!(fs::read(output.dir.join("current"))?.ends_with(b"  rotated\n"));
        fs::remove_dir_all(&root)
    }
}
