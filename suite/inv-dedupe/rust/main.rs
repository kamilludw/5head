use std::cmp::Ordering;
use std::collections::HashMap;

use lib::math::cos;
use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: u32 = 20_000;
const ENTRIES_PER_ITERATION: usize = 20_000;

const MIN_LAT: f64 = 36.0;
const MIN_LON: f64 = -10.0;
const CELL_DEGREES: f64 = 0.0025;
const COLUMNS: i32 = 16_000;

const MAX_METRES: f64 = 100.0;
const METRES_PER_DEGREE: f64 = 111_195.0;
const RADIAN: f64 = 0.017453292519943295;

struct Entry {
    id: u32,
    name: String,
    lat: f64,
    lon: f64,
}

/// An entry made ready for comparison.
struct Listing {
    id: u32,
    name: String,
    trigrams: Vec<u32>,
    lat: f64,
    lon: f64,
    cos_lat: f64,
}

struct Links {
    clusters: Clusters,
    compared: u32,
    matched: u32,
    total_similarity: f64,
}

// --- Names

/// Of a lower-case character: a letter, a digit or a space.
fn fold(char: char) -> char {
    match char {
        'a'..='z' | '0'..='9' => char,
        'á' | 'à' | 'ä' | 'å' => 'a',
        'é' | 'è' | 'ë' => 'e',
        'ó' | 'ö' | 'ø' => 'o',
        'ú' | 'ü' => 'u',
        _ => ' ',
    }
}

fn is_noise(word: &str) -> bool {
    matches!(word, "the" | "screen" | "digital")
}

fn spell_out(word: &str) -> &str {
    match word {
        "st" | "str" => "street",
        "stn" => "station",
        "mkt" => "market",
        "brg" => "bridge",
        "cstl" => "castle",
        _ => word,
    }
}

fn normalise(name: &str) -> String {
    let folded: String = name.to_lowercase().chars().map(fold).collect();
    let words: Vec<&str> = folded.split_whitespace().filter(|word| !is_noise(word)).map(spell_out).collect();
    words.join(" ")
}

fn digit_of(char: u8) -> u32 {
    match char {
        b' ' => 0,
        b'a'.. => u32::from(char - b'a') + 1,
        _ => u32::from(char - b'0') + 27,
    }
}

/// Sorted, without repeats.
fn trigrams_of(name: &str) -> Vec<u32> {
    let padded = format!(" {name} ");
    let mut trigrams: Vec<u32> =
        padded.as_bytes().windows(3).map(|w| (digit_of(w[0]) * 37 + digit_of(w[1])) * 37 + digit_of(w[2])).collect();
    trigrams.sort_unstable();
    trigrams.dedup();
    trigrams
}

/// Shared over all, of two sorted lists.
fn similarity(a: &[u32], b: &[u32]) -> f64 {
    let mut shared = 0;
    let (mut i, mut j) = (0, 0);
    while i < a.len() && j < b.len() {
        match a[i].cmp(&b[j]) {
            Ordering::Less => i += 1,
            Ordering::Greater => j += 1,
            Ordering::Equal => {
                shared += 1;
                i += 1;
                j += 1;
            }
        }
    }
    f64::from(shared) / (a.len() + b.len() - shared as usize) as f64
}

// --- Linking

/// Union-find: every member's parent. The root of a cluster is its earliest member.
struct Clusters(Vec<u32>);

impl Clusters {
    fn new(size: usize) -> Self {
        Self((0..size as u32).collect())
    }

    fn root_of(&mut self, member: usize) -> usize {
        let parents = &mut self.0;
        let mut n = member;
        while parents[n] as usize != n {
            parents[n] = parents[parents[n] as usize];
            n = parents[n] as usize;
        }
        n
    }

    fn join(&mut self, a: usize, b: usize) {
        let (root_a, root_b) = (self.root_of(a), self.root_of(b));
        self.0[root_a.max(root_b)] = root_a.min(root_b) as u32;
    }
}

impl Listing {
    fn new(entry: &Entry) -> Self {
        let name = normalise(&entry.name);
        let trigrams = trigrams_of(&name);
        Self { id: entry.id, name, trigrams, lat: entry.lat, lon: entry.lon, cos_lat: cos(entry.lat * RADIAN) }
    }

    fn is_near(&self, other: &Self) -> bool {
        let dy = (self.lat - other.lat) * METRES_PER_DEGREE;
        let dx = (self.lon - other.lon) * METRES_PER_DEGREE * self.cos_lat;
        dx * dx + dy * dy <= MAX_METRES * MAX_METRES
    }
}

fn link(listings: &[Listing], threshold: f64) -> Links {
    let mut links = Links { clusters: Clusters::new(listings.len()), compared: 0, matched: 0, total_similarity: 0.0 };
    let mut cells: HashMap<i32, Vec<usize>> = HashMap::new();
    for (n, listing) in listings.iter().enumerate() {
        let row = ((listing.lat - MIN_LAT) / CELL_DEGREES).floor() as i32;
        let column = ((listing.lon - MIN_LON) / CELL_DEGREES).floor() as i32;
        for r in row - 1..=row + 1 {
            for c in column - 1..=column + 1 {
                for &earlier in cells.get(&(r * COLUMNS + c)).into_iter().flatten() {
                    let other = &listings[earlier];
                    if !listing.is_near(other) {
                        continue;
                    }
                    links.compared += 1;
                    let score = similarity(&listing.trigrams, &other.trigrams);
                    if score < threshold {
                        continue;
                    }
                    links.matched += 1;
                    links.total_similarity += score;
                    links.clusters.join(n, earlier);
                }
            }
        }
        cells.entry(row * COLUMNS + column).or_default().push(n);
    }
    links
}

fn hash_clusters(hash: &mut Hash, listings: &[Listing], clusters: &mut Clusters) {
    let mut sizes = vec![0; listings.len()];
    let mut survivors: Vec<&Listing> = listings.iter().collect();
    for (n, listing) in listings.iter().enumerate() {
        let root = clusters.root_of(n);
        sizes[root] += 1;
        if listing.name.len() > survivors[root].name.len() {
            survivors[root] = listing;
        }
    }
    for (root, listing) in listings.iter().enumerate() {
        if sizes[root] < 2 {
            continue;
        }
        hash.add(listing.id);
        hash.add(sizes[root]);
        hash.add(survivors[root].id);
        hash.add_string(&survivors[root].name);
    }
}

// --- The feed

const SHORT_FORMS: [(&str, &str); 6] = [
    ("Street", "St."),
    ("Street", "Str"),
    ("Station", "Stn"),
    ("Market", "Mkt"),
    ("Bridge", "Brg"),
    ("Castle", "Cstl"),
];
const ACCENTS: [(&str, &str); 4] = [("a", "å"), ("o", "ø"), ("e", "é"), ("u", "ü")];

fn lay_out(layout: u32, name: &str, Screen { city, venue, .. }: &Screen) -> String {
    match layout {
        0 => format!("{venue} {name} ({city})"),
        1 => format!("{name}, {city} - {venue}"),
        _ => format!("The {venue} screen, {name}, {city}"),
    }
}

fn messy_name(rng: &mut Rng, screen: &Screen) -> String {
    let (long, short) = SHORT_FORMS[rng.below(SHORT_FORMS.len() as u32) as usize];
    let mut name = lay_out(rng.below(3), &screen.name.replacen(long, short, 1), screen);
    if let Some((plain, accented)) = ACCENTS.get(rng.below(8) as usize) {
        name = name.replace(plain, accented);
    }
    name = match rng.below(4) {
        0 => name.to_uppercase(),
        1 => name.to_lowercase(),
        _ => name,
    };
    let mut chars: Vec<char> = name.chars().collect();
    let typo = rng.below(4);
    let at = rng.below(chars.len() as u32 - 1) as usize;
    match typo {
        0 => chars.swap(at, at + 1),
        1 => drop(chars.remove(at)),
        _ => {}
    }
    chars.into_iter().collect()
}

fn make_feed() -> Vec<Entry> {
    let mut rng = Rng::new(55);
    let mut feed = Vec::new();
    for screen in make_pool(SCREENS, 4) {
        let name = format!("{}, {} {}", screen.name, screen.city, screen.venue);
        feed.push(Entry { id: 0, name, lat: screen.lat, lon: screen.lon });
        let copies = if rng.below(3) == 0 { 1 + rng.below(3) } else { 0 };
        for _ in 0..copies {
            let name = messy_name(&mut rng, &screen);
            let lat = screen.lat + (rng.float() - 0.5) * 0.0012;
            let lon = screen.lon + (rng.float() - 0.5) * 0.0012;
            feed.push(Entry { id: 0, name, lat, lon });
        }
    }
    for n in (1..feed.len()).rev() {
        feed.swap(n, rng.below(n as u32 + 1) as usize);
    }
    for (id, entry) in (1..).zip(&mut feed) {
        entry.id = id;
    }
    feed
}

fn main() {
    let feed = make_feed();

    run(|i| {
        let mut rng = Rng::new(i);
        let first = rng.below((feed.len() - ENTRIES_PER_ITERATION) as u32) as usize;
        let threshold = 0.55 + rng.float() * 0.25;
        let listings: Vec<Listing> = feed[first..first + ENTRIES_PER_ITERATION].iter().map(Listing::new).collect();
        let mut links = link(&listings, threshold);
        let mut hash = Hash::default();
        hash.add(links.compared);
        hash.add(links.matched);
        hash.add_float(links.total_similarity);
        hash_clusters(&mut hash, &listings, &mut links.clusters);
        hash.value()
    });
}
