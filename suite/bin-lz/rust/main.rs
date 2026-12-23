use std::fmt::Write;

use lib::{Hash, Rng, run};

const LOG_SIZE: usize = 5_242_880;
const TEXT_SIZE: usize = 4_194_304;
const BLOCK_SIZE: usize = 262_144;

const TABLE_BITS: u32 = 14;
const MIN_MATCH: usize = 4;
const MAX_OFFSET: usize = 65_535;
/// The format wants the end of a block free of matches.
const LAST_MATCH_START: usize = 12;
const LAST_LITERALS: usize = 5;

// --- Compressing

fn push_length(out: &mut Vec<u8>, mut length: usize) {
    while length >= 255 {
        out.push(255);
        length -= 255;
    }
    out.push(length as u8);
}

fn push_literals(out: &mut Vec<u8>, literals: &[u8], match_nibble: usize) {
    let count = literals.len();
    out.push((count.min(15) << 4 | match_nibble) as u8);
    if count >= 15 {
        push_length(out, count - 15);
    }
    out.extend_from_slice(literals);
}

fn push_sequence(out: &mut Vec<u8>, literals: &[u8], offset: usize, match_length: usize) {
    let extra = match_length - MIN_MATCH;
    push_literals(out, literals, extra.min(15));
    out.push(offset as u8);
    out.push((offset >> 8) as u8);
    if extra >= 15 {
        push_length(out, extra - 15);
    }
}

fn read_word(input: &[u8], at: usize) -> u32 {
    let b = &input[at..at + 4];
    u32::from(b[0]) | u32::from(b[1]) << 8 | u32::from(b[2]) << 16 | u32::from(b[3]) << 24
}

fn compress(input: &[u8]) -> Vec<u8> {
    let mut table: Vec<Option<u32>> = vec![None; 1 << TABLE_BITS];
    let mut out = Vec::with_capacity(input.len() + input.len() / 255 + 16);
    let mut literals = 0;
    let mut pos = 0;
    while pos + LAST_MATCH_START <= input.len() {
        let word = read_word(input, pos);
        let slot = (word.wrapping_mul(2_654_435_761) >> (32 - TABLE_BITS)) as usize;
        let candidate = table[slot].replace(pos as u32).map(|at| at as usize);
        let Some(candidate) = candidate.filter(|&at| pos - at <= MAX_OFFSET && read_word(input, at) == word) else {
            pos += 1;
            continue;
        };
        let mut end = pos + MIN_MATCH;
        let offset = pos - candidate;
        while end + LAST_LITERALS < input.len() && input[end] == input[end - offset] {
            end += 1;
        }
        push_sequence(&mut out, &input[literals..pos], offset, end - pos);
        pos = end;
        literals = end;
    }
    push_literals(&mut out, &input[literals..], 0);
    out
}

// --- Decompressing

struct Reader<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> u8 {
        let byte = self.bytes[self.pos];
        self.pos += 1;
        byte
    }

    /// A length that starts with four bits of the token.
    fn length(&mut self, nibble: u8) -> usize {
        let mut length = usize::from(nibble);
        if nibble < 15 {
            return length;
        }
        loop {
            let byte = self.byte();
            length += usize::from(byte);
            if byte < 255 {
                return length;
            }
        }
    }
}

fn decompress(packed: &[u8], original_size: usize) -> Vec<u8> {
    let mut reader = Reader { bytes: packed, pos: 0 };
    let mut out = Vec::with_capacity(original_size);
    loop {
        let token = reader.byte();
        let literals = reader.length(token >> 4);
        out.extend_from_slice(&packed[reader.pos..reader.pos + literals]);
        reader.pos += literals;
        if reader.pos == packed.len() {
            return out;
        }
        let low = usize::from(reader.byte());
        let offset = low | usize::from(reader.byte()) << 8;
        for _ in 0..MIN_MATCH + reader.length(token & 15) {
            out.push(out[out.len() - offset]);
        }
    }
}

// --- The log

fn make_time(ms: u32) -> String {
    let seconds = ms / 1000;
    let minutes = seconds / 60;
    let hours = minutes / 60;
    let (day, hour, minute, second) = (5 + hours / 24, hours % 24, minutes % 60, seconds % 60);
    format!("2026-10-{day:02}T{hour:02}:{minute:02}:{second:02}.{:03}Z", ms % 1000)
}

fn make_event(rng: &mut Rng) -> String {
    let kind = rng.below(10);
    let screen = format!("SCR-{:06}", 1 + rng.below(3000));
    match kind {
        0..6 => {
            let campaign = 1 + rng.below(80);
            let shown = 7800 + rng.below(8) * 1000 + rng.below(400);
            let load = 20 + rng.below(300);
            format!("INFO player {screen} played cmp-{campaign:03} for {shown} ms, loaded in {load} ms")
        }
        6 => format!("WARN player {screen} skipped cmp-{:03}: creative is not in the cache", 1 + rng.below(80)),
        7 => {
            let lost = rng.below(90_000);
            format!("ERROR network {screen} lost its connection for {lost} ms, retry {}", 1 + rng.below(5))
        }
        _ => {
            let files = 1 + rng.below(40);
            let size = rng.next_u32();
            format!("INFO sync {screen} fetched {files} files, {size} bytes, etag {:08x}", rng.next_u32())
        }
    }
}

fn make_log() -> Vec<u8> {
    let mut rng = Rng::new(1);
    let mut text = String::new();
    let mut time = 0;
    while text.len() < LOG_SIZE {
        time += rng.below(400);
        writeln!(text, "{} {}", make_time(time), make_event(&mut rng)).expect("a string takes any text");
    }
    text.truncate(LOG_SIZE);
    text.into_bytes()
}

fn main() {
    let log = make_log();

    run(|i| {
        let start = Rng::new(i).below((LOG_SIZE - TEXT_SIZE + 1) as u32) as usize;
        let mut hash = Hash::default();
        for (n, block) in log[start..start + TEXT_SIZE].as_chunks::<BLOCK_SIZE>().0.iter().enumerate() {
            let packed = compress(block);
            assert!(decompress(&packed, block.len()) == block, "block {n} did not survive");
            if i % 8 == 7 {
                hash.add_bytes(&packed);
            } else {
                hash.add(packed.len() as u32);
            }
        }
        hash.value()
    });
}
