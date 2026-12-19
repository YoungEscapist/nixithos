// Compile the actual installer and dashboard helpers without the full UI.
mod plan;
mod navigation;

use std::io::{self, BufRead};

fn main() {
    for line in io::stdin().lock().lines() {
        let line = line.unwrap();
        let mut fields = line.split_whitespace();
        let name = fields.next().unwrap();
        let v: Vec<usize> = fields.map(|s| s.parse().unwrap()).collect();
        let bit = |i: usize| v[i] != 0;
        let result = match name {
            "disk" => plan::eligible((v[0] as u64) << 20, bit(1), bit(2), bit(3), bit(4)) as usize,
            "layout" => plan::valid_layout(bit(0), bit(1), bit(2), bit(3), bit(4), bit(5)) as usize,
            "confirm" => navigation::confirm(bit(0), bit(1), bit(2), bit(3)) as usize,
            "page" => navigation::next_page(v[0], v[1], bit(2)),
            _ => panic!("unexpected operation"),
        };
        println!("{result}");
    }
}
