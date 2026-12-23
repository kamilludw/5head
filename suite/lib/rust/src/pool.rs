use crate::math::{cos, sin};
use crate::{Hash, Rng};

/// One digital screen in the fake inventory pool.
#[derive(Clone, Debug, PartialEq)]
pub struct Screen {
    pub id: u32,
    pub code: String,
    pub name: String,
    pub country: String,
    pub city: String,
    pub lat: f64,
    pub lon: f64,
    pub venue: String,
    pub width: u32,
    pub height: u32,
    pub floor_cents: u32,
    pub weekly_impressions: u32,
    pub open_hour: u32,
    /// Exclusive; at most 24.
    pub close_hour: u32,
    /// Bit `c` is set if advertiser category `c` may not run here.
    pub blocked_categories: u32,
    pub tags: Vec<String>,
}

pub const CATEGORY_COUNT: u32 = 24;
pub const CITY_COUNT: usize = 120;
pub const COUNTRIES: [&str; 12] = ["AT", "BE", "DK", "EE", "ES", "FI", "FR", "GB", "IE", "NL", "NO", "SE"];
#[rustfmt::skip]
pub const VENUES: [&str; 16] = [
    "airport", "bus_shelter", "cafe", "cinema", "gym", "mall", "metro", "office",
    "petrol", "pub", "rail", "retail", "stadium", "street", "supermarket", "university",
];
#[rustfmt::skip]
pub const TAGS: [&str; 32] = [
    "24h", "accessible", "atrium", "audio", "bright", "canopy", "central", "corner",
    "curved", "dimmed", "double", "eyelevel", "food", "footfall", "heritage", "highway",
    "indoor", "landmark", "leisure", "night", "outdoor", "park", "premium", "queue",
    "riverside", "roadside", "school", "seaside", "station", "tourist", "transit", "weekend",
];
const SIZES: [(u32, u32); 5] = [(1080, 1920), (1920, 1080), (768, 1366), (1280, 720), (2160, 3840)];
#[rustfmt::skip]
const SYLLABLES: [&str; 24] = [
    "bar", "cor", "dun", "el", "fen", "gar", "hol", "ing", "jor", "kir", "lun", "mar",
    "nor", "os", "pel", "quin", "ros", "sund", "tor", "ul", "ver", "wick", "yar", "zel",
];
#[rustfmt::skip]
const STREETS: [&str; 12] = [
    "Harbour", "Station", "Market", "Church", "Mill", "Castle",
    "Bridge", "Garden", "King", "Queen", "North", "South",
];

struct City {
    name: String,
    country: &'static str,
    lat: f64,
    lon: f64,
}

fn pick(rng: &mut Rng, from: &[&'static str]) -> &'static str {
    from[rng.below(from.len() as u32) as usize]
}

fn make_cities() -> Vec<City> {
    let mut rng = Rng::new(7);
    (0..CITY_COUNT)
        .map(|i| {
            let name: String = (0..3).map(|_| pick(&mut rng, &SYLLABLES)).collect();
            City {
                name: format!("{}{}-{i}", name[..1].to_uppercase(), &name[1..]),
                country: COUNTRIES[i % COUNTRIES.len()],
                lat: 37.0 + rng.float() * 28.0,
                lon: -9.0 + rng.float() * 38.0,
            }
        })
        .collect()
}

/// The same `count` and `seed` give the same pool in every language.
pub fn make_pool(count: u32, seed: u32) -> Vec<Screen> {
    let cities = make_cities();
    let mut rng = Rng::new(seed);
    (1..=count)
        .map(|id| {
            // Squaring skews screens towards the first cities.
            let u = rng.float();
            let city = &cities[(u * u * CITY_COUNT as f64) as usize];
            let angle = rng.float() * std::f64::consts::TAU;
            let distance = rng.float() * 0.15;
            let (width, height) = SIZES[rng.below(5) as usize];
            let open_hour = if rng.below(4) == 0 { 0 } else { 5 + rng.below(4) };
            // Struct fields are evaluated in the order written, which is the order the other languages draw in.
            Screen {
                id,
                code: format!("SCR-{id:06}"),
                name: format!("{} Street {}", pick(&mut rng, &STREETS), 1 + rng.below(300)),
                country: city.country.into(),
                city: city.name.clone(),
                lat: city.lat + distance * sin(angle),
                lon: city.lon + distance * cos(angle),
                venue: pick(&mut rng, &VENUES).into(),
                width,
                height,
                floor_cents: 50 + rng.below(1950),
                weekly_impressions: 500 + rng.below(1000) * rng.below(400),
                open_hour,
                close_hour: if open_hour == 0 { 24 } else { 20 + rng.below(5) },
                blocked_categories: rng.next_u32() & rng.next_u32() & rng.next_u32() & 0xff_ffff,
                tags: make_tags(&mut rng),
            }
        })
        .collect()
}

fn make_tags(rng: &mut Rng) -> Vec<String> {
    let start = rng.below(32) as usize;
    let count = rng.below(5) as usize;
    (0..count).map(|k| TAGS[(start + k * 7) % 32].into()).collect()
}

/// Expected impressions for each hour of the week, Monday 00:00 first; 0 while the screen is off.
pub fn hourly_impressions(screen: &Screen) -> Vec<i32> {
    let mut rng = Rng::new(screen.id);
    (0..168)
        .map(|h| {
            let hour = h % 24;
            if hour < screen.open_hour || hour >= screen.close_hour {
                return 0;
            }
            let commute = if hour == 8 || hour == 17 { 3 } else { 1 };
            let weekend = if h >= 120 { 2 } else { 3 };
            let scaled = u64::from(screen.weekly_impressions) * commute * weekend * u64::from(50 + rng.below(100));
            (scaled / 50_000) as i32
        })
        .collect()
}

pub fn hash_screen(hash: &mut Hash, s: &Screen) {
    hash.add(s.id);
    for text in [&s.code, &s.name, &s.country, &s.city, &s.venue].into_iter().chain(&s.tags) {
        hash.add_string(text);
    }
    hash.add_float(s.lat);
    hash.add_float(s.lon);
    for n in [s.width, s.height, s.floor_cents, s.weekly_impressions, s.open_hour, s.close_hour, s.blocked_categories] {
        hash.add(n);
    }
}
