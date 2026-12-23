use std::collections::HashSet;

use lib::pool::{COUNTRIES, Screen, make_pool};
use lib::{Hash, Rng, run};
use serde::Serialize;

mod feeds;
mod rules;

use feeds::*;
use rules::{CAMPAIGNS, Decision, decide};

const START: u32 = 1_798_020_000;
#[rustfmt::skip]
const CODES: [&str; 10] = ["clear", "fair", "partly", "overcast", "drizzle", "showers", "sleet", "snow", "mist", "haze"];
#[rustfmt::skip]
const TEAMS: [&str; 8] = ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"];
#[rustfmt::skip]
const STATUSES: [&str; 8] = ["live", "live", "scheduled", "scheduled", "scheduled", "final", "postponed", "suspended"];
#[rustfmt::skip]
const SKUS: [&str; 12] = [
    "umbrella", "lemonade", "scarf", "flat-white", "poncho", "sun-cream",
    "gloves", "iced-tea", "boots", "cap", "muffin", "thermos",
];

fn taken_at(s: u32) -> u32 {
    START + s * 10_800
}

fn pick(rng: &mut Rng, from: &[&str]) -> String {
    from[rng.below(from.len() as u32) as usize].into()
}

fn make_snapshot(s: u32, cities: &[&str]) -> Snapshot {
    let mut rng = Rng::new(100 + s);
    let rng = &mut rng;
    let now = taken_at(s);
    let weather = RawWeather {
        observations: [cities, cities]
            .concat()
            .into_iter()
            .map(|city| RawObservation {
                city: city.into(),
                at: now - rng.below(3600),
                code: pick(rng, &CODES),
                temp_deci: make_temperature(rng),
            })
            .collect(),
    };
    let fixtures = RawFixtures {
        matches: (0..200)
            .map(|id| RawMatch {
                id,
                country: pick(rng, &COUNTRIES),
                home: pick(rng, &TEAMS),
                away: pick(rng, &TEAMS),
                kickoff: now - 7200 + rng.below(43_200),
                status: pick(rng, &STATUSES),
                score: (rng.below(4) != 0).then(|| Score { home: rng.below(5), away: rng.below(5) }),
                updated_at: now - rng.below(900),
            })
            .collect(),
    };
    let stock = RawStock {
        stores: cities
            .iter()
            .chain(cities.iter().step_by(10))
            .map(|city| RawStore {
                city: (*city).into(),
                updated_at: now - rng.below(4500),
                levels: SKUS.map(|sku| make_level(rng, sku)).into(),
            })
            .collect(),
    };
    let prices = RawPrices {
        prices: COUNTRIES
            .iter()
            .flat_map(|country| SKUS.map(|sku| (country, sku)))
            .map(|(country, sku)| RawPrice {
                country: (*country).into(),
                sku: sku.into(),
                cents: rng.below(3000) as i32 - 50,
                list_cents: (rng.below(2) == 0).then(|| 1500 + rng.below(2500) as i32),
                valid_until: now - 600 + rng.below(20_000),
            })
            .collect(),
    };
    let mut texts = [to_json(&weather), to_json(&fixtures), to_json(&stock), to_json(&prices)];
    if let Some(cut) = texts.get_mut(s as usize) {
        cut.truncate(cut.len() - 2);
    }
    let [weather, fixtures, stock, prices] = texts;
    Snapshot { weather, fixtures, stock, prices }
}

fn make_temperature(rng: &mut Rng) -> Option<i32> {
    match rng.below(20) {
        0 => None,
        1 => Some(9999),
        _ => Some(rng.below(480) as i32 - 120),
    }
}

fn make_level(rng: &mut Rng, sku: &str) -> RawLevel {
    RawLevel {
        sku: sku.into(),
        qty: rng.below(40) as i32 - 2,
        reserved: (rng.below(3) == 0).then(|| rng.below(8) as i32),
    }
}

fn cities_of(pool: &[Screen]) -> Vec<&str> {
    let mut seen = HashSet::new();
    pool.iter().map(|s| s.city.as_str()).filter(|city| seen.insert(*city)).collect()
}

#[derive(Serialize)]
struct Document<'a> {
    now: u32,
    feeds: [FeedState; 4],
    decisions: Vec<Decision<'a>>,
}

#[derive(Serialize)]
struct FeedState {
    name: &'static str,
    status: Status,
    kept: u32,
    rejected: u32,
}

impl FeedState {
    fn of<T>(name: &'static str, feed: &Feed<T>) -> Self {
        Self { name, status: feed.status, kept: feed.kept, rejected: feed.rejected }
    }
}

fn to_json(value: &impl Serialize) -> String {
    serde_json::to_string(value).expect("these types always serialise")
}

fn main() {
    let pool = make_pool(25_000, 1);
    let cities = cities_of(&pool);
    let snapshots: Vec<Snapshot> = (0..7).map(|s| make_snapshot(s, &cities)).collect();

    run(|i| {
        let now = taken_at(i % 7) + Rng::new(i).below(1800);
        let feeds = load_feeds(&snapshots[(i % 7) as usize]);
        let document = Document {
            now,
            feeds: [
                FeedState::of("weather", &feeds.weather),
                FeedState::of("fixtures", &feeds.fixtures),
                FeedState::of("stock", &feeds.stock),
                FeedState::of("prices", &feeds.prices),
            ],
            decisions: pool
                .iter()
                .map(|screen| decide(screen, &CAMPAIGNS[((screen.id + i) % 4) as usize], &feeds, now))
                .collect(),
        };

        let mut hash = Hash::default();
        let text = to_json(&document);
        if i % 8 == 7 {
            hash.add_bytes(text.as_bytes());
        } else {
            hash.add(text.len() as u32);
        }
        hash.value()
    });
}
