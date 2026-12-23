use std::collections::HashMap;
use std::fmt::Write;
use std::ops::Range;

use lib::{Hash, Rng, run};

const DOCUMENTS: u32 = 8;
const LINES: usize = 3000;
const CONTEXT: usize = 3;
#[rustfmt::skip]
const WORDS: [&str; 24] = [
    "screen", "loop", "slot", "region", "street", "floor", "price", "window", "hour", "day", "list", "map",
    "when", "then", "else", "return", "set", "get", "from", "to", "count", "limit", "first", "last",
];

/// These old lines give way to those new ones.
struct Change {
    old: Range<usize>,
    new: Range<usize>,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Keep,
    Drop,
    Add,
}

struct HunkLine<'a> {
    kind: Kind,
    text: &'a str,
}

struct Hunk<'a> {
    old_start: usize,
    old_count: usize,
    new_start: usize,
    new_count: usize,
    lines: Vec<HunkLine<'a>>,
}

impl Kind {
    fn prefix(self) -> char {
        match self {
            Kind::Keep => ' ',
            Kind::Drop => '-',
            Kind::Add => '+',
        }
    }
}

fn draw_line(rng: &mut Rng) -> String {
    let indent = "  ".repeat(rng.below(4) as usize);
    match rng.below(10) {
        0 => String::new(),
        1 => indent + "}",
        _ => {
            let count = 2 + rng.below(6);
            let words: Vec<&str> = (0..count).map(|_| WORDS[rng.below(WORDS.len() as u32) as usize]).collect();
            indent + &words.join(" ")
        }
    }
}

fn make_document(seed: u32) -> String {
    let mut rng = Rng::new(seed);
    let lines: Vec<String> = (0..LINES).map(|_| draw_line(&mut rng)).collect();
    lines.join("\n")
}

fn revise(rng: &mut Rng, text: &str) -> String {
    let mut revised: Vec<String> = Vec::new();
    let mut lines = text.split('\n');
    while let Some(line) = lines.next() {
        let fate = rng.below(100);
        let fresh = match fate {
            0..3 => continue,
            9 => {
                for _ in 0..rng.below(20) {
                    lines.next();
                }
                continue;
            }
            3..9 => 1,
            10 => 1 + rng.below(20),
            _ => 0,
        };
        for _ in 0..fresh {
            revised.push(draw_line(rng));
        }
        if fate >= 6 {
            revised.push(line.to_owned());
        }
    }
    revised.join("\n")
}

/// Equal lines get equal numbers.
fn number_lines<'a>(lines: &[&'a str], numbers: &mut HashMap<&'a str, u32>) -> Vec<u32> {
    let mut number_of = |line| {
        let next = numbers.len() as u32;
        *numbers.entry(line).or_insert(next)
    };
    lines.iter().map(|&line| number_of(line)).collect()
}

/// How far each diagonal `k = x - y` got in the old version; diagonal 0 is in the middle.
struct Reach {
    centre: i32,
    furthest: Vec<i32>,
}

impl Reach {
    fn new(centre: usize) -> Self {
        Self { centre: centre as i32, furthest: vec![0; 2 * centre + 1] }
    }

    fn at(&self, k: i32) -> i32 {
        self.furthest[(self.centre + k) as usize]
    }

    fn set(&mut self, k: i32, x: i32) {
        self.furthest[(self.centre + k) as usize] = x;
    }

    /// A copy of the diagonals from `-d` to `d`.
    fn window(&self, d: i32) -> Self {
        let diagonals = (self.centre - d) as usize..=(self.centre + d) as usize;
        Self { centre: d, furthest: self.furthest[diagonals].to_vec() }
    }

    /// Whether the best way to diagonal `k` in round `d` adds a line, coming from `k + 1`.
    fn comes_by_adding(&self, k: i32, d: i32) -> bool {
        k == -d || (k != d && self.at(k - 1) < self.at(k + 1))
    }
}

/// Myers' greedy algorithm: for each round but the last, how far the diagonals got.
fn find_rounds(old: &[u32], new: &[u32]) -> Vec<Reach> {
    let mut rounds = Vec::new();
    let mut reach = Reach::new(old.len() + new.len() + 1);
    for d in 0.. {
        for k in (-d..=d).step_by(2) {
            let start = if reach.comes_by_adding(k, d) { reach.at(k + 1) } else { reach.at(k - 1) + 1 };
            let mut x = start as usize;
            let mut y = (start - k) as usize;
            while x < old.len() && y < new.len() && old[x] == new[y] {
                x += 1;
                y += 1;
            }
            reach.set(k, x as i32);
            if x >= old.len() && y >= new.len() {
                return rounds;
            }
        }
        rounds.push(reach.window(d));
    }
    unreachable!("the last round is at most the sum of the lengths")
}

/// Follows the rounds back from the end of both versions.
fn find_changes(rounds: &[Reach], old_length: usize, new_length: usize) -> Vec<Change> {
    let mut changes: Vec<Change> = Vec::new();
    let mut k = old_length as i32 - new_length as i32;
    for reach in rounds.iter().rev() {
        // The window of round d - 1.
        let d = reach.centre + 1;
        let is_added = reach.comes_by_adding(k, d);
        k += if is_added { 1 } else { -1 };
        let old_start = reach.at(k) as usize;
        let new_start = (reach.at(k) - k) as usize;
        let old_end = if is_added { old_start } else { old_start + 1 };
        let new_end = if is_added { new_start + 1 } else { new_start };
        match changes.last_mut() {
            Some(next) if next.old.start == old_end && next.new.start == new_end => {
                next.old.start = old_start;
                next.new.start = new_start;
            }
            _ => changes.push(Change { old: old_start..old_end, new: new_start..new_end }),
        }
    }
    changes.reverse();
    changes
}

fn make_hunk<'a>(changes: &[Change], old: &[&'a str], new: &[&'a str]) -> Hunk<'a> {
    let first = &changes[0];
    let before = first.old.start.min(CONTEXT);
    let old_start = first.old.start - before;
    let mut lines = Vec::new();
    let mut push = |kind, from: &[&'a str]| lines.extend(from.iter().map(|&text| HunkLine { kind, text }));
    let mut at = old_start;
    let (mut added, mut dropped) = (0, 0);
    for change in changes {
        push(Kind::Keep, &old[at..change.old.start]);
        push(Kind::Drop, &old[change.old.clone()]);
        push(Kind::Add, &new[change.new.clone()]);
        dropped += change.old.len();
        added += change.new.len();
        at = change.old.end;
    }
    push(Kind::Keep, &old[at..old.len().min(at + CONTEXT)]);
    Hunk {
        old_start,
        old_count: lines.len() - added,
        new_start: first.new.start - before,
        new_count: lines.len() - dropped,
        lines,
    }
}

fn make_hunks<'a>(changes: &[Change], old: &[&'a str], new: &[&'a str]) -> Vec<Hunk<'a>> {
    changes
        .chunk_by(|a, b| b.old.start - a.old.end <= 2 * CONTEXT)
        .map(|together| make_hunk(together, old, new))
        .collect()
}

fn format_patch(hunks: &[Hunk]) -> String {
    let mut text = String::new();
    for hunk in hunks {
        let Hunk { old_start, old_count, new_start, new_count, lines } = hunk;
        writeln!(text, "@@ -{},{old_count} +{},{new_count} @@", old_start + 1, new_start + 1)
            .expect("a string takes any text");
        for line in lines {
            text.push(line.kind.prefix());
            text.push_str(line.text);
            text.push('\n');
        }
    }
    text
}

fn apply_patch<'a>(old: &[&'a str], hunks: &[Hunk<'a>]) -> Result<Vec<&'a str>, String> {
    let mut result = Vec::new();
    let mut at = 0;
    for hunk in hunks {
        result.extend(&old[at..hunk.old_start]);
        at = hunk.old_start;
        for line in &hunk.lines {
            if line.kind != Kind::Add {
                if old.get(at) != Some(&line.text) {
                    return Err(format!("the patch does not fit at line {}", at + 1));
                }
                at += 1;
            }
            if line.kind != Kind::Drop {
                result.push(line.text);
            }
        }
    }
    result.extend(&old[at..]);
    Ok(result)
}

fn main() {
    let documents: Vec<String> = (1..=DOCUMENTS).map(make_document).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for text in &documents {
            let revised = revise(&mut rng, text);
            let old: Vec<&str> = text.split('\n').collect();
            let new: Vec<&str> = revised.split('\n').collect();

            let mut numbers = HashMap::new();
            let old_numbers = number_lines(&old, &mut numbers);
            let rounds = find_rounds(&old_numbers, &number_lines(&new, &mut numbers));
            let hunks = make_hunks(&find_changes(&rounds, old.len(), new.len()), &old, &new);
            let patch = format_patch(&hunks);
            let patched = apply_patch(&old, &hunks).expect("the patch fits");
            assert_eq!(patched.join("\n"), revised, "the patch does not lead to the new version");

            hash.add(rounds.len() as u32);
            for hunk in &hunks {
                for n in [hunk.old_start, hunk.old_count, hunk.new_start, hunk.new_count] {
                    hash.add(n as u32);
                }
            }
            hash.add(patch.len() as u32);
            if i % 8 == 7 {
                hash.add_bytes(patch.as_bytes());
            }
        }
        hash.value()
    });
}
