use std::collections::HashMap;

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Sky {
    Sun,
    Cloud,
    Rain,
    Snow,
    Fog,
}

pub struct Weather {
    pub at: u32,
    pub sky: Sky,
    pub temp_deci: i32,
}

/// Live if it has a score.
pub struct Match {
    pub id: u32,
    pub at: u32,
    pub home: String,
    pub away: String,
    pub kickoff: u32,
    pub score: Option<Score>,
}

pub struct Stock {
    pub at: u32,
    pub available: HashMap<String, i32>,
}

pub struct Price {
    pub cents: i32,
    pub was_cents: Option<i32>,
    pub discount_pct: i32,
    pub valid_until: u32,
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Status {
    Ok,
    Unavailable,
}

pub struct Feed<T> {
    pub status: Status,
    pub kept: u32,
    pub rejected: u32,
    pub by_key: HashMap<String, T>,
}

impl<T> Feed<T> {
    fn empty(status: Status) -> Self {
        Self { status, kept: 0, rejected: 0, by_key: HashMap::new() }
    }
}

pub struct Feeds {
    pub weather: Feed<Weather>,
    pub fixtures: Feed<Vec<Match>>,
    pub stock: Feed<Stock>,
    pub prices: Feed<HashMap<String, Price>>,
}

// The raw types are what the providers send.

#[derive(Deserialize, Serialize)]
pub struct RawWeather {
    pub observations: Vec<RawObservation>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RawObservation {
    pub city: String,
    pub at: u32,
    pub code: String,
    pub temp_deci: Option<i32>,
}

#[derive(Deserialize, Serialize)]
pub struct RawFixtures {
    pub matches: Vec<RawMatch>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RawMatch {
    pub id: u32,
    pub country: String,
    pub home: String,
    pub away: String,
    pub kickoff: u32,
    pub status: String,
    pub score: Option<Score>,
    pub updated_at: u32,
}

#[derive(Deserialize, Serialize)]
pub struct Score {
    pub home: u32,
    pub away: u32,
}

#[derive(Deserialize, Serialize)]
pub struct RawStock {
    pub stores: Vec<RawStore>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RawStore {
    pub city: String,
    pub updated_at: u32,
    pub levels: Vec<RawLevel>,
}

#[derive(Deserialize, Serialize)]
pub struct RawLevel {
    pub sku: String,
    pub qty: i32,
    pub reserved: Option<i32>,
}

#[derive(Deserialize, Serialize)]
pub struct RawPrices {
    pub prices: Vec<RawPrice>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RawPrice {
    pub country: String,
    pub sku: String,
    pub cents: i32,
    pub list_cents: Option<i32>,
    pub valid_until: u32,
}

pub struct Snapshot {
    pub weather: String,
    pub fixtures: String,
    pub stock: String,
    pub prices: String,
}

pub fn load_feeds(snapshot: &Snapshot) -> Feeds {
    Feeds {
        weather: load(&snapshot.weather, normalise_weather),
        fixtures: load(&snapshot.fixtures, normalise_fixtures),
        stock: load(&snapshot.stock, normalise_stock),
        prices: load(&snapshot.prices, normalise_prices),
    }
}

fn load<'a, R: Deserialize<'a>, T>(text: &'a str, normalise: fn(R) -> Feed<T>) -> Feed<T> {
    serde_json::from_str(text).map_or_else(|_| Feed::empty(Status::Unavailable), normalise)
}

fn sky_of(code: &str) -> Option<Sky> {
    match code {
        "clear" | "fair" => Some(Sky::Sun),
        "partly" | "overcast" => Some(Sky::Cloud),
        "drizzle" | "showers" => Some(Sky::Rain),
        "sleet" | "snow" => Some(Sky::Snow),
        "mist" => Some(Sky::Fog),
        _ => None,
    }
}

fn normalise_weather(raw: RawWeather) -> Feed<Weather> {
    let mut feed = Feed::empty(Status::Ok);
    for RawObservation { city, at, code, temp_deci } in raw.observations {
        let (Some(sky), Some(temp_deci @ -600..=600)) = (sky_of(&code), temp_deci) else {
            feed.rejected += 1;
            continue;
        };
        feed.kept += 1;
        if feed.by_key.get(&city).is_none_or(|known: &Weather| known.at < at) {
            feed.by_key.insert(city, Weather { at, sky, temp_deci });
        }
    }
    feed
}

fn normalise_fixtures(raw: RawFixtures) -> Feed<Vec<Match>> {
    let mut feed = Feed::empty(Status::Ok);
    for RawMatch { id, country, home, away, kickoff, status, score, updated_at } in raw.matches {
        let score = match (status.as_str(), score) {
            ("final" | "postponed", _) => continue,
            ("live", Some(score)) => Some(score),
            ("scheduled", _) => None,
            _ => {
                feed.rejected += 1;
                continue;
            }
        };
        feed.kept += 1;
        let matches: &mut Vec<Match> = feed.by_key.entry(country).or_default();
        matches.push(Match { id, at: updated_at, home, away, kickoff, score });
    }
    for matches in feed.by_key.values_mut() {
        matches.sort_unstable_by_key(|m| (m.kickoff, m.id));
    }
    feed
}

fn normalise_stock(raw: RawStock) -> Feed<Stock> {
    let mut feed = Feed::empty(Status::Ok);
    for RawStore { city, updated_at, levels } in raw.stores {
        let mut available = HashMap::new();
        for RawLevel { sku, qty, reserved } in levels {
            if qty < 0 {
                feed.rejected += 1;
                continue;
            }
            feed.kept += 1;
            available.insert(sku, (qty - reserved.unwrap_or(0)).max(0));
        }
        if feed.by_key.get(&city).is_none_or(|known: &Stock| known.at < updated_at) {
            feed.by_key.insert(city, Stock { at: updated_at, available });
        }
    }
    feed
}

fn normalise_prices(raw: RawPrices) -> Feed<HashMap<String, Price>> {
    let mut feed = Feed::empty(Status::Ok);
    for RawPrice { country, sku, cents, list_cents, valid_until } in raw.prices {
        if cents <= 0 {
            feed.rejected += 1;
            continue;
        }
        feed.kept += 1;
        let was_cents = list_cents.filter(|list| *list > cents);
        let discount_pct = was_cents.map_or(0, |was| (was - cents) * 100 / was);
        let by_sku: &mut HashMap<String, Price> = feed.by_key.entry(country).or_default();
        by_sku.insert(sku, Price { cents, was_cents, discount_pct, valid_until });
    }
    feed
}
