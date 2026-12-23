use lib::pool::Screen;
use serde::Serialize;

use crate::feeds::{Feeds, Match, Price, Sky, Weather};

enum Condition {
    Sky(&'static [Sky]),
    Temperature { from: i32, to: i32 },
    MatchLive,
    MatchSoon,
    Stock { at_least: i32 },
    Discount { at_least_pct: i32 },
    Hours { from: u32, to: u32 },
    Venue(&'static [&'static str]),
}

struct Variant {
    id: &'static str,
    when: &'static [Condition],
}

pub struct Campaign {
    id: &'static str,
    sku: &'static str,
    max_age: MaxAge,
    /// In order of preference; the last one has no conditions.
    variants: &'static [Variant],
}

/// Seconds.
struct MaxAge {
    weather: u32,
    fixtures: u32,
    stock: u32,
}

#[derive(Serialize)]
pub struct Decision<'a> {
    screen: &'a str,
    campaign: &'a str,
    variant: &'a str,
    rank: usize,
    show: Show<'a>,
    stale: Vec<&'static str>,
    until: u32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Show<'a> {
    city: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    sky: Option<Sky>,
    #[serde(skip_serializing_if = "Option::is_none")]
    temp_deci: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    r#match: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    available: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    cents: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    was_cents: Option<i32>,
}

#[rustfmt::skip]
pub const CAMPAIGNS: [Campaign; 4] = {
    use Condition::{Discount, Hours, MatchLive, MatchSoon, Stock, Temperature, Venue};
    [
        Campaign {
            id: "rainwear",
            sku: "umbrella",
            max_age: MaxAge { weather: 3600, fixtures: 900, stock: 7200 },
            variants: &[
                Variant { id: "rain-deal", when: &[Condition::Sky(&[Sky::Rain, Sky::Snow]), Stock { at_least: 5 }, Discount { at_least_pct: 20 }] },
                Variant { id: "rain-nearby", when: &[Condition::Sky(&[Sky::Rain, Sky::Snow]), Stock { at_least: 1 }] },
                Variant { id: "grey-commute", when: &[Condition::Sky(&[Sky::Cloud, Sky::Fog]), Venue(&["bus_shelter", "metro", "rail", "street"])] },
                Variant { id: "dry-deal", when: &[Discount { at_least_pct: 30 }] },
                Variant { id: "cold-snap", when: &[Temperature { from: -600, to: 50 }] },
                Variant { id: "brand", when: &[] },
            ],
        },
        Campaign {
            id: "cold-drinks",
            sku: "lemonade",
            max_age: MaxAge { weather: 5400, fixtures: 600, stock: 3600 },
            variants: &[
                Variant { id: "heatwave", when: &[Temperature { from: 280, to: 600 }, Stock { at_least: 10 }] },
                Variant { id: "sunny-match", when: &[Condition::Sky(&[Sky::Sun]), MatchLive] },
                Variant { id: "warm-deal", when: &[Temperature { from: 200, to: 600 }, Discount { at_least_pct: 15 }] },
                Variant { id: "evening", when: &[Hours { from: 17, to: 23 }, Venue(&["cinema", "mall", "pub", "stadium"])] },
                Variant { id: "in-stock", when: &[Stock { at_least: 20 }] },
                Variant { id: "brand", when: &[] },
            ],
        },
        Campaign {
            id: "match-day",
            sku: "scarf",
            max_age: MaxAge { weather: 7200, fixtures: 1800, stock: 7200 },
            variants: &[
                Variant { id: "live-score", when: &[MatchLive, Venue(&["gym", "metro", "pub", "stadium", "street"])] },
                Variant { id: "kick-off-soon", when: &[MatchSoon, Stock { at_least: 1 }] },
                Variant { id: "cold-stand", when: &[Temperature { from: -600, to: 80 }, Stock { at_least: 1 }] },
                Variant { id: "after-work", when: &[Hours { from: 16, to: 20 }, Discount { at_least_pct: 10 }] },
                Variant { id: "brand", when: &[] },
            ],
        },
        Campaign {
            id: "coffee",
            sku: "flat-white",
            max_age: MaxAge { weather: 1800, fixtures: 1200, stock: 5400 },
            variants: &[
                Variant { id: "frosty", when: &[Temperature { from: -600, to: 30 }, Hours { from: 5, to: 20 }] },
                Variant { id: "rainy-break", when: &[Condition::Sky(&[Sky::Rain, Sky::Fog]), Venue(&["office", "retail", "university"])] },
                Variant { id: "half-time", when: &[MatchLive, Venue(&["pub", "stadium"])] },
                Variant { id: "offer", when: &[Discount { at_least_pct: 25 }, Stock { at_least: 1 }] },
                Variant { id: "morning", when: &[Hours { from: 5, to: 11 }] },
                Variant { id: "brand", when: &[] },
            ],
        },
    ]
};

const HOUR: u32 = 3600;
const SOON: u32 = 4 * HOUR;

fn utc_offset(country: &str) -> u32 {
    match country {
        "GB" | "IE" => 0,
        "EE" | "FI" => 2,
        _ => 1,
    }
}

/// What a rule may look at, with stale data already gone.
struct Live<'a> {
    now: u32,
    hour: u32,
    venue: &'a str,
    weather: Option<&'a Weather>,
    current_match: Option<&'a Match>,
    available: Option<i32>,
    price: Option<&'a Price>,
}

/// Rejects expired data, and keeps what expired and when the rest will.
struct Freshness {
    now: u32,
    until: u32,
    stale: Vec<&'static str>,
}

impl Freshness {
    fn accept(&mut self, feed: &'static str, expires: u32) -> bool {
        if expires <= self.now {
            self.stale.push(feed);
            return false;
        }
        self.until = self.until.min(expires);
        true
    }
}

pub fn decide<'a>(screen: &'a Screen, campaign: &'a Campaign, feeds: &Feeds, now: u32) -> Decision<'a> {
    let mut fresh = Freshness { now, until: (now / HOUR + 1) * HOUR, stale: Vec::new() };
    let live = look_up(screen, campaign, feeds, &mut fresh);
    let rank = campaign
        .variants
        .iter()
        .position(|variant| variant.when.iter().all(|condition| condition.holds(&live)))
        .expect("the last variant has no conditions");
    Decision {
        screen: &screen.code,
        campaign: campaign.id,
        variant: campaign.variants[rank].id,
        rank,
        show: Show {
            city: &screen.city,
            sky: live.weather.map(|w| w.sky),
            temp_deci: live.weather.map(|w| w.temp_deci),
            r#match: live.current_match.map(describe),
            available: live.available,
            cents: live.price.map(|p| p.cents),
            was_cents: live.price.and_then(|p| p.was_cents),
        },
        stale: fresh.stale,
        until: fresh.until,
    }
}

fn look_up<'a>(screen: &'a Screen, campaign: &Campaign, feeds: &'a Feeds, fresh: &mut Freshness) -> Live<'a> {
    let Campaign { sku, max_age, .. } = campaign;
    let now = fresh.now;
    Live {
        now,
        hour: (now / HOUR + utc_offset(&screen.country)) % 24,
        venue: &screen.venue,
        weather: feeds.weather.by_key.get(&screen.city).filter(|w| fresh.accept("weather", w.at + max_age.weather)),
        current_match: feeds
            .fixtures
            .by_key
            .get(&screen.country)
            .and_then(|matches| current_match(matches, now))
            .filter(|m| fresh.accept("fixtures", m.at + max_age.fixtures)),
        available: feeds
            .stock
            .by_key
            .get(&screen.city)
            .filter(|stock| fresh.accept("stock", stock.at + max_age.stock))
            .and_then(|stock| stock.available.get(*sku).copied()),
        price: feeds
            .prices
            .by_key
            .get(&screen.country)
            .and_then(|by_sku| by_sku.get(*sku))
            .filter(|price| fresh.accept("prices", price.valid_until)),
    }
}

fn current_match(matches: &[Match], now: u32) -> Option<&Match> {
    matches.iter().find(|m| m.score.is_some()).or_else(|| matches.iter().find(|m| m.kickoff > now))
}

impl Condition {
    fn holds(&self, live: &Live) -> bool {
        match self {
            Self::Sky(any) => live.weather.is_some_and(|w| any.contains(&w.sky)),
            Self::Temperature { from, to } => live.weather.is_some_and(|w| (*from..*to).contains(&w.temp_deci)),
            Self::MatchLive => live.current_match.is_some_and(|m| m.score.is_some()),
            Self::MatchSoon => live.current_match.is_some_and(|m| m.score.is_none() && m.kickoff - live.now <= SOON),
            Self::Stock { at_least } => live.available.is_some_and(|n| n >= *at_least),
            Self::Discount { at_least_pct } => live.price.is_some_and(|p| p.discount_pct >= *at_least_pct),
            Self::Hours { from, to } => (*from..*to).contains(&live.hour),
            Self::Venue(any) => any.contains(&live.venue),
        }
    }
}

fn describe(m: &Match) -> String {
    match &m.score {
        Some(score) => format!("{} {}–{} {}", m.home, score.home, score.away, m.away),
        None => format!("{} v {}", m.home, m.away),
    }
}
