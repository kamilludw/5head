mod utf;

use lib::{Hash, Rng, run};

use utf::{Decoded, REPLACEMENT, decode_utf8, encode_utf16, push_utf8, utf16_to_utf8};

const SOURCE: usize = 12_000_000;
const WINDOW: usize = 4_000_000;
const CLASSES: usize = 11;

fn draw_run(rng: &mut Rng) -> Vec<u32> {
    let (shortest, lengths, first, count) = match rng.below(20) {
        0..12 => (4, 12, 0x20, 95),
        12..16 => (1, 4, 0x80, 0x780),
        16..19 => (1, 6, 0x800, 0xf000),
        _ => (1, 3, 0x10000, 0x10_0000),
    };
    (0..shortest + rng.below(lengths))
        .map(|_| match first + rng.below(count) {
            // Skip the surrogates.
            code_point @ 0xd800..0x10000 => code_point + 0x800,
            code_point => code_point,
        })
        .collect()
}

fn draw_damage(rng: &mut Rng) -> Vec<u8> {
    let kind = rng.below(8);
    let mut between = |first: u32, count| (first + rng.below(count)) as u8;
    match kind {
        0 => vec![between(0x80, 64)],
        1 => vec![0xe1, between(0x80, 64)],
        2 => vec![0xf1, between(0x80, 64), between(0x80, 64)],
        3 => vec![0xc0, between(0x80, 64)],
        4 => vec![0xe0, between(0x80, 32), between(0x80, 64)],
        5 => vec![0xed, between(0xa0, 32), between(0x80, 64)],
        6 => vec![0xf4, between(0x90, 48), between(0x80, 64), between(0x80, 64)],
        _ => vec![between(0xf5, 11)],
    }
}

fn make_source(rng: &mut Rng) -> Vec<u8> {
    let mut bytes = Vec::new();
    while bytes.len() < SOURCE {
        for code_point in draw_run(rng) {
            push_utf8(&mut bytes, code_point);
        }
        if rng.below(8) == 0 {
            bytes.extend(draw_damage(rng));
        }
    }
    bytes
}

fn class_of(code_point: u32) -> usize {
    match code_point {
        0x20 => 0,
        0x30..=0x39 => 1,
        0x41..=0x5a => 2,
        0x61..=0x7a => 3,
        0..0x80 => 4,
        0x80..0x100 => 5,
        0x100..0x800 => 6,
        REPLACEMENT => 7,
        0xe000..=0xf8ff => 8,
        0x800..0x10000 => 9,
        _ => 10,
    }
}

fn count_classes(code_points: &[u32]) -> [u32; CLASSES] {
    let mut counts = [0; CLASSES];
    for &code_point in code_points {
        counts[class_of(code_point)] += 1;
    }
    counts
}

fn main() {
    let source = make_source(&mut Rng::new(1));

    run(|i| {
        let start = Rng::new(i).below((SOURCE - WINDOW) as u32 + 1) as usize;
        let Decoded { code_points, replacements } = decode_utf8(&source[start..start + WINDOW]);
        let counts = count_classes(&code_points);
        let utf16 = encode_utf16(&code_points);
        let utf8 = utf16_to_utf8(&utf16);

        let mut hash = Hash::default();
        hash.add(replacements);
        for count in counts {
            hash.add(count);
        }
        hash.add(utf16.len() as u32);
        if i % 8 == 7 {
            hash.add_bytes(&utf8);
        } else {
            hash.add(utf8.len() as u32);
        }
        hash.value()
    });
}
