pub const REPLACEMENT: u32 = 0xfffd;

pub struct Decoded {
    pub code_points: Vec<u32>,
    pub replacements: u32,
}

/// Replaces every maximal subpart of a bad sequence with one U+FFFD.
pub fn decode_utf8(bytes: &[u8]) -> Decoded {
    let mut code_points = Vec::with_capacity(bytes.len());
    let mut replacements = 0;
    let mut at = 0;
    while at < bytes.len() {
        let lead = bytes[at];
        at += 1;
        // `allowed` is what the next byte may be.
        let (mut missing, mut code_point, mut allowed) = match lead {
            0x00..=0x7f => {
                code_points.push(u32::from(lead));
                continue;
            }
            0xc2..=0xdf => (1, u32::from(lead & 0x1f), 0x80..=0xbf),
            0xe0 => (2, 0, 0xa0..=0xbf),
            0xed => (2, 0xd, 0x80..=0x9f),
            0xe1..=0xef => (2, u32::from(lead & 0x0f), 0x80..=0xbf),
            0xf0 => (3, 0, 0x90..=0xbf),
            0xf1..=0xf3 => (3, u32::from(lead & 0x07), 0x80..=0xbf),
            0xf4 => (3, 4, 0x80..=0x8f),
            _ => {
                code_points.push(REPLACEMENT);
                replacements += 1;
                continue;
            }
        };
        while missing > 0 && at < bytes.len() && allowed.contains(&bytes[at]) {
            code_point = code_point << 6 | u32::from(bytes[at] & 0x3f);
            at += 1;
            missing -= 1;
            allowed = 0x80..=0xbf;
        }
        if missing > 0 {
            code_point = REPLACEMENT;
            replacements += 1;
        }
        code_points.push(code_point);
    }
    Decoded { code_points, replacements }
}

pub fn push_utf8(out: &mut Vec<u8>, code_point: u32) {
    let continuation = |shift: u32| 0x80 | (code_point >> shift & 0x3f) as u8;
    match code_point {
        0..0x80 => out.push(code_point as u8),
        0x80..0x800 => out.extend([0xc0 | (code_point >> 6) as u8, continuation(0)]),
        0x800..0x10000 => out.extend([0xe0 | (code_point >> 12) as u8, continuation(6), continuation(0)]),
        _ => out.extend([0xf0 | (code_point >> 18) as u8, continuation(12), continuation(6), continuation(0)]),
    }
}

/// Little-endian.
pub fn encode_utf16(code_points: &[u32]) -> Vec<u8> {
    let mut out = Vec::with_capacity(code_points.len() * 4);
    let mut push_unit = |unit: u32| out.extend([unit as u8, (unit >> 8) as u8]);
    for &code_point in code_points {
        if code_point < 0x10000 {
            push_unit(code_point);
        } else {
            let offset = code_point - 0x10000;
            push_unit(0xd800 | offset >> 10);
            push_unit(0xdc00 | offset & 0x3ff);
        }
    }
    out
}

/// For well-formed little-endian UTF-16.
pub fn utf16_to_utf8(bytes: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(bytes.len() / 2 * 3);
    let mut at = 0;
    let mut read_unit = || {
        let pair = bytes.get(at..at + 2)?;
        at += 2;
        Some(u32::from(pair[0]) | u32::from(pair[1]) << 8)
    };
    while let Some(unit) = read_unit() {
        let mut code_point = unit;
        if (0xd800..=0xdbff).contains(&unit) {
            let low = read_unit().expect("a high surrogate has a partner");
            code_point = 0x10000 + ((unit & 0x3ff) << 10) + (low & 0x3ff);
        }
        push_utf8(&mut out, code_point);
    }
    out
}
