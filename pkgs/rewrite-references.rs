// Fixed-width replacements in a NAR stream. Match the first 32 bytes of
// each spelling using a two-byte skip table, then verify the entire pattern.
use std::collections::HashMap;
use std::env;
use std::io::{self, Read, Write};
use std::path::Path;

const WIDTH: usize = 32;
struct Rule {
    from: Vec<u8>,
    to: Vec<u8>,
}
struct Rules {
    shift: Vec<u8>,
    hits: HashMap<u16, Vec<Rule>>,
    longest: usize,
}

fn pair(bytes: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([bytes[at], bytes[at + 1]])
}

fn wide(text: &[u8]) -> Vec<u8> {
    let mut result = Vec::with_capacity(text.len() * 2);
    for &c in text {
        result.push(c);
        result.push(0);
    }
    result.pop();
    result
}

impl Rules {
    fn new() -> Self {
        Self {
            shift: vec![(WIDTH - 1) as u8; 65536],
            hits: HashMap::new(),
            longest: WIDTH,
        }
    }

    fn path(&mut self, old: &str, new: &str) -> Result<(), String> {
        fn basename(path: &str) -> &[u8] {
            Path::new(path)
                .file_name()
                .unwrap_or_default()
                .as_encoded_bytes()
        }
        let a = basename(old);
        let b = basename(new);
        if a.len() != b.len()
            || a.get(WIDTH) != Some(&b'-')
            || b.get(WIDTH) != Some(&b'-')
            || !a.is_ascii()
            || !b.is_ascii()
        {
            return Err(format!(
                "cannot rewrite {old} to {new}: expected equal-length store names"
            ));
        }

        // If a package changes name, try the whole basename first. Shared
        // linker strings may contain just the hash or a different suffix.
        if a[WIDTH..] != b[WIDTH..] {
            self.add(a.to_vec(), b.to_vec());
            self.add(wide(a), wide(b));
        }
        self.add(a[..WIDTH].to_vec(), b[..WIDTH].to_vec());
        self.add(wide(&a[..WIDTH]), wide(&b[..WIDTH]));
        Ok(())
    }

    fn add(&mut self, from: Vec<u8>, to: Vec<u8>) {
        self.longest = self.longest.max(from.len());
        // A two-byte suffix that never occurs in a pattern prefix rules out
        // all of the next WIDTH-1 starting positions. For a known pair, only
        // skip as far as the rightmost possible alignment with any prefix.
        for i in 0..WIDTH - 1 {
            let d = &mut self.shift[pair(&from, i) as usize];
            *d = (*d).min((WIDTH - 2 - i) as u8);
        }
        self.hits
            .entry(pair(&from, WIDTH - 2))
            .or_default()
            .push(Rule { from, to });
    }

    fn replace(&self, buf: &mut [u8], eof: bool) -> usize {
        // Defer a partial basename until the next read, even if its hash
        // alone already matches. At EOF accept a trailing hash by itself.
        let need = if eof { WIDTH } else { self.longest };
        let mut i = 0;
        while i + need <= buf.len() {
            let key = pair(buf, i + WIDTH - 2);
            let d = self.shift[key as usize];
            if d != 0 {
                i += d as usize;
                continue;
            }
            if let Some(rule) = self.hits[&key]
                .iter()
                .find(|r| buf[i..].starts_with(&r.from))
            {
                buf[i..i + rule.to.len()].copy_from_slice(&rule.to);
                i += rule.to.len();
            } else {
                i += 1;
            }
        }
        if eof {
            buf.len()
        } else {
            i
        }
    }

    fn stream(&self, mut input: impl Read, mut output: impl Write) -> io::Result<()> {
        let mut buf = vec![0; 128 * 1024 + self.longest];
        let mut keep = 0;
        loop {
            let n = input.read(&mut buf[keep..])?;
            let end = keep + n;
            let used = self.replace(&mut buf[..end], n == 0);
            output.write_all(&buf[..used])?;
            if n == 0 {
                return output.flush();
            }
            // Only the unprocessed suffix can be part of a crossing match.
            buf.copy_within(used..end, 0);
            keep = end - used;
        }
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut rules = Rules::new();
    let mut args = env::args().skip(1);
    while let Some(old) = args.next() {
        let new = args.next().ok_or("expected a replacement path")?;
        rules.path(&old, &new)?;
    }
    rules.stream(io::stdin().lock(), io::stdout().lock())?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    const A: &str = "0123456789abcdfghijklmnpqrsvwxyz-old.pkg";
    const B: &str = "zyxwvsrqpnmlkjihgfdcba9876543210-new.pkg";

    #[test]
    fn boundaries() {
        let mut rules = Rules::new();
        rules.path(A, B).unwrap();
        let a = A.as_bytes();
        let b = B.as_bytes();
        let src = [
            &b"\x00p"[..],
            a,
            a,
            &wide(a),
            &[0],
            &a[..WIDTH],
            b"-oldXpkg",
            &wide(&a[..WIDTH]),
        ]
        .concat();
        let dst = [
            &b"\x00p"[..],
            b,
            b,
            &wide(b),
            &[0],
            &b[..WIDTH],
            b"-oldXpkg",
            &wide(&b[..WIDTH]),
        ]
        .concat();
        for split in 0..=src.len() {
            let input = src[..split].chain(&src[split..]);
            let mut out = vec![];
            rules.stream(input, &mut out).unwrap();
            assert_eq!(out, dst, "split at {split}");
        }
    }

    #[test]
    fn shared_prefix_and_size() {
        let mut rules = Rules::new();
        assert!(rules.path(A, "short").is_err());
        assert!(rules.path(A, &format!("{B}x")).is_err());
        assert!(rules.path("foo", "bar").is_err());
        rules.path(A, B).unwrap();
        let other = A.replacen('1', "3", 1);
        let replacement = B.replace("new.pkg", "old.pkg");
        rules.path(&other, &replacement).unwrap();
        let input = format!("{}\n{other}{A}", "0".repeat(131_061));
        let mut out = Vec::new();
        rules.stream(input.as_bytes(), &mut out).unwrap();
        assert_eq!(
            out,
            format!("{}\n{replacement}{B}", "0".repeat(131_061)).as_bytes()
        );
    }
}
