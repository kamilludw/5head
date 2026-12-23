use std::cmp::Reverse;
use std::collections::HashMap;

use lib::math::exp;
use lib::pool::{COUNTRIES, VENUES};
use lib::{Hash, Rng, run};

const DAYS: u32 = 28;
const AUCTIONS_PER_DAY: usize = 10_000;
const BLOCKS: usize = 6;
const LEVELS: usize = 4;

struct Auction {
    country: &'static str,
    venue: &'static str,
    block: u32,
    floor_cents: u32,
    /// 0 if nobody bid.
    highest: u32,
    /// 0 if fewer than two bid.
    second: u32,
}

#[derive(Default)]
struct Segment {
    highest: Vec<u32>,
    second: Vec<u32>,
}

struct Floor {
    auctions: usize,
    cents: u32,
    expected: f64,
}

#[derive(Default)]
struct Takings {
    sold: u32,
    cents: u32,
}

#[derive(Default)]
struct Replay {
    auctions: u32,
    learnt: Takings,
    old: Takings,
    /// How many auctions got their floor from the n-th of their segments.
    levels: [u32; LEVELS],
}

// --- Learning

impl Auction {
    /// The segments of an auction, from fine to coarse.
    fn keys(&self) -> [String; LEVELS] {
        let Self { country, venue, block, .. } = self;
        [format!("{country}|{venue}|{block}"), format!("{country}|{venue}"), (*country).into(), "all".into()]
    }
}

fn group_by_segment(days: &[Vec<Auction>]) -> HashMap<String, Segment> {
    let mut segments: HashMap<String, Segment> = HashMap::new();
    for auction in days.iter().flatten().filter(|auction| auction.highest > 0) {
        for key in auction.keys() {
            let segment = segments.entry(key).or_default();
            segment.highest.push(auction.highest);
            segment.second.push(auction.second);
        }
    }
    segments
}

impl Segment {
    /// The floor that would have earned the most.
    fn best_floor(&mut self) -> Floor {
        let Self { highest, second } = self;
        highest.sort_unstable_by_key(|&bid| Reverse(bid));
        second.sort_unstable_by_key(|&bid| Reverse(bid));
        let mut best = 0;
        let mut cents = 0;
        let mut paid_second = 0;
        let mut second_sum = 0;
        for (n, &floor) in highest.iter().enumerate() {
            while paid_second < second.len() && second[paid_second] >= floor {
                second_sum += i64::from(second[paid_second]);
                paid_second += 1;
            }
            // Among equal bids only the last counts every sale; those before it come out lower and do no harm.
            let revenue = second_sum + i64::from(floor) * (n as i64 + 1 - paid_second as i64);
            if revenue >= best {
                best = revenue;
                cents = floor;
            }
        }
        Floor { auctions: highest.len(), cents, expected: best as f64 / highest.len() as f64 }
    }
}

fn learn(segments: &mut HashMap<String, Segment>, least: usize) -> HashMap<&str, Floor> {
    segments
        .iter_mut()
        .filter(|(_, segment)| segment.highest.len() >= least)
        .map(|(key, segment)| (key.as_str(), segment.best_floor()))
        .collect()
}

// --- Replaying

impl Takings {
    fn sell(&mut self, auction: &Auction, floor_cents: u32) {
        if auction.highest < floor_cents {
            return;
        }
        self.sold += 1;
        self.cents += auction.second.max(floor_cents);
    }
}

fn replay(auctions: &[Auction], floors: &HashMap<&str, Floor>) -> HashMap<&'static str, Replay> {
    let mut replays: HashMap<&str, Replay> =
        COUNTRIES.into_iter().map(|country| (country, Replay::default())).collect();
    for auction in auctions {
        let country = replays.entry(auction.country).or_default();
        let keys = auction.keys();
        let found = keys.iter().enumerate().find_map(|(level, key)| Some((level, floors.get(key.as_str())?)));
        let floor_cents = match found {
            Some((level, floor)) => {
                country.levels[level] += 1;
                floor.cents
            }
            None => auction.floor_cents,
        };
        country.auctions += 1;
        country.learnt.sell(auction, floor_cents);
        country.old.sell(auction, auction.floor_cents);
    }
    replays
}

// --- Setup

struct Market {
    rng: Rng,
    country_worth: [f64; COUNTRIES.len()],
    venue_worth: [f64; VENUES.len()],
    block_worth: [f64; BLOCKS],
}

impl Market {
    fn new(mut rng: Rng) -> Self {
        let country_worth = COUNTRIES.map(|_| f64::from(80 + rng.below(240)));
        let venue_worth = VENUES.map(|_| 0.5 + rng.float());
        let block_worth = [(); BLOCKS].map(|()| 0.6 + rng.float() * 0.8);
        Self { rng, country_worth, venue_worth, block_worth }
    }

    fn draw_auction(&mut self, day: u32) -> Auction {
        let rng = &mut self.rng;
        let u = rng.float();
        let country = (u * u * COUNTRIES.len() as f64) as usize;
        let v = rng.float();
        let venue = (v * v * VENUES.len() as f64) as usize;
        let block = rng.below(BLOCKS as u32);
        let floor_cents = 30 + rng.below(100);
        let worth = self.country_worth[country]
            * self.venue_worth[venue]
            * self.block_worth[block as usize]
            * (1.0 + 0.01 * f64::from(day));
        let mut highest = 0;
        let mut second = 0;
        for _ in 0..rng.below(7) {
            let z = (rng.float() + rng.float() + rng.float() + rng.float() - 2.0) * 0.9;
            let bid = (worth * exp(z)).floor() as u32;
            if bid > highest {
                second = highest;
                highest = bid;
            } else if bid > second {
                second = bid;
            }
        }
        Auction { country: COUNTRIES[country], venue: VENUES[venue], block, floor_cents, highest, second }
    }
}

fn main() {
    let mut market = Market::new(Rng::new(91));
    let history: Vec<Vec<Auction>> =
        (0..DAYS).map(|day| (0..AUCTIONS_PER_DAY).map(|_| market.draw_auction(day)).collect()).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let day = 14 + rng.below(14) as usize;
        let learning_days = 7 + rng.below(8) as usize;
        let least = 60 + rng.below(240) as usize;
        let mut segments = group_by_segment(&history[day - learning_days..day]);
        let segment_count = segments.len();
        let floors = learn(&mut segments, least);
        let mut hash = Hash::default();
        hash.add(segment_count as u32);
        hash.add(floors.len() as u32);
        let mut keys: Vec<&str> = floors.keys().copied().collect();
        keys.sort_unstable();
        for key in keys {
            let floor = &floors[key];
            hash.add_string(key);
            hash.add(floor.auctions as u32);
            hash.add(floor.cents);
            hash.add_float(floor.expected);
        }
        let replays = replay(&history[day], &floors);
        for country in COUNTRIES {
            let Replay { auctions, learnt, old, levels } = &replays[country];
            for n in [*auctions, learnt.sold, learnt.cents, old.sold, old.cents].iter().chain(levels) {
                hash.add(*n);
            }
            let lift = if old.cents == 0 { 0.0 } else { f64::from(learnt.cents) / f64::from(old.cents) - 1.0 };
            hash.add_float(lift);
        }
        hash.value()
    });
}
