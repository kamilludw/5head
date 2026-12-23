use lib::{Hash, Rng, run};

const TEXTS: u32 = 5;
const LINES: u32 = 8000;

#[rustfmt::skip]
const NAME_WORDS: [&str; 24] = [
    "HARBOUR", "station", "mARKET", "café", "Straße", "été", "garden", "QUEEN", "north", "bRidge", "Ærø", "MILL",
    "señora", "church", "KÖNIG", "arcade", "über", "terminal", "EAST", "øst", "platform", "Tower", "lÅNG", "exit",
];
#[rustfmt::skip]
const CITIES: [&str; 12] = [
    "Barcor", "Dunel", "Fengar", "Holing", "Jorkir", "Lunmar", "Noros", "Pelquin", "Rossund", "Torul", "Verwick", "Yarzel",
];
const REGIONS: [&str; 8] = ["North", "East", "South", "West", "Central", "Coast", "Hills", "Islands"];
#[rustfmt::skip]
const ASCII_WORDS: [&str; 30] = [
    "the", "screen", "shows", "new", "offers", "every", "morning", "and", "news", "at", "night", "before", "trains", "leave",
    "for", "city", "centre", "with", "fresh", "coffee", "near", "platform", "open", "until", "late", "weekend", "tickets",
    "from", "today", "only",
];
#[rustfmt::skip]
const LATIN_WORDS: [&str; 12] = [
    "café", "crème", "brûlée", "smørrebrød", "naïve", "garçon", "señor", "für", "grün", "größe", "dès", "à",
];
const EMOJI: [&str; 6] = ["🎉", "🚆", "☕", "🎬", "🍕", "👍🏽"];
#[rustfmt::skip]
const TAGS: [&str; 10] = [
    "24h", "indoor", "outdoor", "transit", "premium", "food", "night", "tourist", "corner", "roadside",
];
const REPLACEMENTS: [&str; 6] = ["big", "très", "evening", "🌙", "x", "fjord"];

struct Row<'a> {
    city: &'a str,
    region: &'a str,
    code: String,
    text: String,
}

fn pick(rng: &mut Rng, words: &[&'static str]) -> &'static str {
    words[rng.below(words.len() as u32) as usize]
}

fn pick_many(rng: &mut Rng, words: &[&'static str], count: u32) -> Vec<&'static str> {
    (0..count).map(|_| pick(rng, words)).collect()
}

fn make_message(rng: &mut Rng) -> String {
    let mut message = String::new();
    for _ in 0..10 + rng.below(12) {
        let words: &[&str] = match rng.below(12) {
            0 => &EMOJI,
            1..=3 => &LATIN_WORDS,
            _ => &ASCII_WORDS,
        };
        message.push_str(pick(rng, words));
        message.push_str(if rng.below(6) == 0 { "  " } else { " " });
    }
    message.trim_end().to_owned()
}

fn make_line(rng: &mut Rng, n: u32) -> String {
    let code = format!("SCR-{}", n * 7 + rng.below(7));
    let name_words = 2 + rng.below(4);
    let name = pick_many(rng, &NAME_WORDS, name_words).join(" ");
    let city = pick(rng, &CITIES);
    let place = format!("{city}, {}", pick(rng, &REGIONS));
    let message = make_message(rng);
    let tag_count = rng.below(6);
    let tags = pick_many(rng, &TAGS, tag_count).join(", ");
    [code, name, place, message, tags]
        .map(|field| {
            let before = " ".repeat(rng.below(3) as usize);
            before + &field + &" ".repeat(rng.below(3) as usize)
        })
        .join(";")
}

fn make_text(rng: &mut Rng) -> String {
    let lines: Vec<String> = (0..LINES).map(|n| make_line(rng, n)).collect();
    lines.join("\n")
}

/// Only ASCII letters change.
fn title_case(text: &str) -> String {
    let mut starts_word = true;
    text.chars()
        .map(|char| {
            let cased = if starts_word { char.to_ascii_uppercase() } else { char.to_ascii_lowercase() };
            starts_word = char == ' ';
            cased
        })
        .collect()
}

/// The limit is in code points.
fn truncate(mut text: String, limit: usize) -> String {
    if let Some((end, _)) = text.char_indices().nth(limit) {
        text.truncate(end);
        text.push('…');
    }
    text
}

fn tidy_message(message: &str, word: &str, replacement: &str, limit: usize) -> String {
    let replaced = message.replace(word, replacement);
    let mut words: Vec<&str> = replaced.split_whitespace().collect();
    words.reverse();
    truncate(words.join(" "), limit)
}

fn split_trimmed(text: &str, separator: char) -> Vec<&str> {
    text.split(separator).map(str::trim).collect()
}

fn main() {
    let texts: Vec<String> = (1..=TEXTS).map(|seed| make_text(&mut Rng::new(seed))).collect();
    let message_words = [&ASCII_WORDS[..], &LATIN_WORDS].concat();

    run(|i| {
        let mut rng = Rng::new(i);
        let text = &texts[rng.below(TEXTS) as usize];
        let word = pick(&mut rng, &message_words);
        let replacement = pick(&mut rng, &REPLACEMENTS);
        let limit = 30 + rng.below(60) as usize;

        let mut messages_with_word = 0;
        let mut rows: Vec<Row> = text
            .split('\n')
            .map(|line| {
                let fields = split_trimmed(line, ';');
                let [code, name, place, message, tags] = fields[..] else { panic!("a line has five fields") };
                let code = format!("{:0>8}", &code[4..]);
                let name = title_case(name);
                let (city, region) = place.split_once(',').expect("a place has a comma");
                let region = region.trim();
                if message.contains(word) {
                    messages_with_word += 1;
                }
                let tidied = tidy_message(message, word, replacement, limit);
                let tags = split_trimmed(tags, ',').join("|");
                let text = format!("{code};{name:<32};{tidied};{tags}");
                Row { city, region, code, text }
            })
            .collect();
        rows.sort_unstable_by(|a, b| (a.city, a.region, &a.code).cmp(&(b.city, b.region, &b.code)));
        let mut output = Vec::new();
        let mut place = ("", "");
        for row in rows {
            if (row.city, row.region) != place {
                place = (row.city, row.region);
                output.push(format!("# {}/{}", row.region, row.city));
            }
            output.push(row.text);
        }

        let mut hash = Hash::default();
        hash.add(text.matches(word).count() as u32);
        hash.add(messages_with_word);
        let result = output.join("\n");
        if i % 8 == 7 {
            hash.add_bytes(result.as_bytes());
        } else {
            hash.add(result.len() as u32);
        }
        hash.value()
    });
}
