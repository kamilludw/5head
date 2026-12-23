use std::cmp::Reverse;
use std::collections::HashMap;
use std::thread;

use lib::{Hash, Rng, run};

const TEXT_BYTES: usize = 20_000_000;
const THREADS: usize = 4;
const PART_BYTES: usize = 4_000_000;
const VOCABULARY: u32 = 100_000;
const TOP: usize = 1000;

#[rustfmt::skip]
const SYLLABLES: [&str; 24] = [
    "ba", "con", "de", "el", "fi", "gra", "ho", "in", "ju", "ker", "lo", "men",
    "na", "or", "pla", "que", "ri", "sta", "tion", "un", "ver", "wi", "yo", "zen",
];

fn make_word(rng: &mut Rng) -> String {
    (0..1 + rng.below(4)).map(|_| SYLLABLES[rng.below(24) as usize]).collect()
}

fn make_text(rng: &mut Rng) -> String {
    let vocabulary: Vec<String> = (0..VOCABULARY).map(|_| make_word(rng)).collect();
    let mut text = String::new();
    let mut starts_sentence = true;
    while text.len() < TEXT_BYTES {
        let u = rng.float();
        let word = &vocabulary[(u * u * u * f64::from(VOCABULARY)) as usize];
        if starts_sentence || rng.below(20) == 0 {
            text.push_str(&word[..1].to_ascii_uppercase());
            text.push_str(&word[1..]);
        } else {
            text.push_str(word);
        }
        let next = rng.below(16);
        starts_sentence = next == 1;
        match next {
            0 => text.push_str(", "),
            1 => text.push_str(". "),
            2 => text.push('-'),
            3 => text.push('\n'),
            4 => text.push_str(&format!(" {} ", rng.below(1000))),
            _ => text.push(' '),
        }
    }
    text
}

/// The first place from `at` on that is not inside a word.
fn find_cut(text: &str, at: usize) -> usize {
    at + text.as_bytes()[at..].iter().take_while(|byte| byte.is_ascii_alphabetic()).count()
}

fn count_words(part: &str) -> HashMap<String, u32> {
    let mut counts = HashMap::new();
    let text = part.to_ascii_lowercase();
    for word in text.split(|char: char| !char.is_ascii_lowercase()).filter(|word| !word.is_empty()) {
        // `entry` would need an owned word each time.
        if let Some(count) = counts.get_mut(word) {
            *count += 1;
        } else {
            counts.insert(word.to_owned(), 1);
        }
    }
    counts
}

fn main() {
    let text = make_text(&mut Rng::new(1));

    run(|i| {
        let start = Rng::new(i).below((TEXT_BYTES - THREADS * PART_BYTES) as u32 + 1) as usize;
        let parts: Vec<HashMap<String, u32>> = thread::scope(|scope| {
            let threads: Vec<_> = (0..THREADS)
                .map(|t| {
                    let from = find_cut(&text, start + t * PART_BYTES);
                    let to = find_cut(&text, start + (t + 1) * PART_BYTES);
                    let part = &text[from..to];
                    scope.spawn(|| count_words(part))
                })
                .collect();
            threads.into_iter().map(|thread| thread.join().expect("counting does not panic")).collect()
        });

        let mut totals: HashMap<String, u32> = HashMap::new();
        let mut words = 0;
        for (word, count) in parts.into_iter().flatten() {
            *totals.entry(word).or_default() += count;
            words += count;
        }
        let mut ranked: Vec<(String, u32)> = totals.into_iter().collect();
        ranked.sort_unstable_by(|(a, m), (b, n)| (Reverse(m), a).cmp(&(Reverse(n), b)));

        let mut hash = Hash::default();
        hash.add(words);
        hash.add(ranked.len() as u32);
        for (word, count) in &ranked[..TOP] {
            hash.add_string(word);
            hash.add(*count);
        }
        hash.value()
    });
}
