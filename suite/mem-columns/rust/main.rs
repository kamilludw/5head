use std::collections::HashMap;

use lib::pool::{COUNTRIES, make_pool};
use lib::{Hash, Rng, run};

const ROWS: usize = 500_000;
const SCREENS: u32 = 20_000;
const CAMPAIGNS: usize = 1500;
const DAYS: usize = 90;
const QUERIES: usize = 10;
const TOP: usize = 10;
const MIN_GROUP_ROWS: u32 = 5;
const SEASONS: [&str; 4] = ["spring", "summer", "autumn", "winter"];
#[rustfmt::skip]
const PRODUCTS: [&str; 12] = [
    "coffee", "shoes", "phone", "car", "bank", "travel",
    "juice", "games", "books", "music", "pizza", "garden",
];
const SECONDS: [i32; 5] = [5, 10, 15, 20, 30];

#[derive(Default)]
struct TextColumn {
    /// The distinct values; a code is a place in this list.
    values: Vec<String>,
    codes: Vec<u16>,
    code_of: HashMap<String, u16>,
}

impl TextColumn {
    fn push(&mut self, value: &str) {
        let code = match self.code_of.get(value) {
            Some(&code) => code,
            None => {
                let code = self.values.len() as u16;
                self.values.push(value.to_owned());
                self.code_of.insert(value.to_owned(), code);
                code
            }
        };
        self.codes.push(code);
    }

    fn narrow(&self, rows: &mut Vec<u32>, is_match: impl Fn(&str) -> bool) {
        let matches: Vec<bool> = self.values.iter().map(|value| is_match(value)).collect();
        rows.retain(|&row| matches[usize::from(self.codes[row as usize])]);
    }
}

#[derive(Default)]
struct Plays {
    day: Vec<i32>,
    hour: Vec<i32>,
    seconds: Vec<i32>,
    impressions: Vec<i32>,
    cents: Vec<i32>,
    country: TextColumn,
    city: TextColumn,
    venue: TextColumn,
    format: TextColumn,
    campaign: TextColumn,
    advertiser: TextColumn,
}

impl Plays {
    fn generate() -> Self {
        let mut campaign_rng = Rng::new(6);
        let campaigns: Vec<(String, String)> = (0..CAMPAIGNS)
            .map(|c| {
                let season = SEASONS[campaign_rng.below(4) as usize];
                let product = PRODUCTS[campaign_rng.below(12) as usize];
                (format!("{season} {product} {c}"), format!("advertiser {}", campaign_rng.below(200)))
            })
            .collect();
        let pool = make_pool(SCREENS, 5);
        let mut rng = Rng::new(7);
        let mut plays = Self::default();
        for row in 0..ROWS {
            let u = rng.float();
            let screen = &pool[(u * u * f64::from(SCREENS)) as usize];
            let v = rng.float();
            let (campaign, advertiser) = &campaigns[(v * v * CAMPAIGNS as f64) as usize];
            plays.day.push((row * DAYS / ROWS) as i32);
            plays.hour.push((screen.open_hour + rng.below(screen.close_hour - screen.open_hour)) as i32);
            plays.seconds.push(SECONDS[rng.below(5) as usize]);
            plays.impressions.push((1 + screen.weekly_impressions * (50 + rng.below(100)) / 10_000) as i32);
            plays.cents.push((1 + screen.floor_cents * (100 + rng.below(200)) / 1000) as i32);
            plays.country.push(&screen.country);
            plays.city.push(&screen.city);
            plays.venue.push(&screen.venue);
            plays.format.push(&format!("{}x{}", screen.width, screen.height));
            plays.campaign.push(campaign);
            plays.advertiser.push(advertiser);
        }
        plays
    }
}

enum Filter<'a> {
    Range { column: &'a [i32], min: i32, max: i32 },
    OneOf { column: &'a TextColumn, values: Vec<&'static str> },
    Contains { column: &'a TextColumn, text: &'static str },
}

impl<'a> Filter<'a> {
    fn draw_text(rng: &mut Rng, plays: &'a Plays) -> Self {
        if rng.below(2) == 0 {
            let count = 3 + rng.below(4);
            let values = (0..count).map(|_| COUNTRIES[rng.below(12) as usize]).collect();
            return Self::OneOf { column: &plays.country, values };
        }
        let words = [&SEASONS[..], &PRODUCTS[..]].concat();
        Self::Contains { column: &plays.campaign, text: words[rng.below(16) as usize] }
    }

    /// Keeps the rows that match.
    fn narrow(&self, rows: &mut Vec<u32>) {
        match self {
            Self::Range { column, min, max } => rows.retain(|&row| {
                let value = column[row as usize];
                value >= *min && value <= *max
            }),
            Self::OneOf { column, values } => column.narrow(rows, |value| values.contains(&value)),
            Self::Contains { column, text } => column.narrow(rows, |value| value.contains(text)),
        }
    }
}

#[derive(Clone, Copy)]
enum Ranking {
    Total,
    Average,
    Rows,
}

struct Query<'a> {
    filters: [Filter<'a>; 3],
    group_by: [&'a TextColumn; 2],
    measure: &'a [i32],
    ranking: Ranking,
}

struct Group<'a> {
    labels: [&'a str; 2],
    rows: u32,
    total: i64,
    average: f64,
}

struct Report<'a> {
    selected: usize,
    groups: u32,
    top: Vec<Group<'a>>,
}

impl Group<'_> {
    fn value(&self, ranking: Ranking) -> f64 {
        match ranking {
            Ranking::Total => self.total as f64,
            Ranking::Average => self.average,
            Ranking::Rows => f64::from(self.rows),
        }
    }
}

impl<'a> Query<'a> {
    fn draw(rng: &mut Rng, plays: &'a Plays) -> Self {
        let hour = rng.below(16) as i32;
        let hours = Filter::Range { column: &plays.hour, min: hour, max: hour + 4 + rng.below(8) as i32 };
        let day = rng.below(60) as i32;
        let days = Filter::Range { column: &plays.day, min: day, max: day + 14 + rng.below(28) as i32 };
        let mut filters = [hours, days, Filter::draw_text(rng, plays)];
        filters.rotate_left(rng.below(3) as usize);
        let Plays { country, city, venue, format, campaign, advertiser, .. } = plays;
        let text_columns = [country, city, venue, format, campaign, advertiser];
        let a = rng.below(6) as usize;
        let b = (a + 1 + rng.below(5) as usize) % 6;
        Self {
            filters,
            group_by: [text_columns[a], text_columns[b]],
            measure: [&plays.cents, &plays.impressions, &plays.seconds][rng.below(3) as usize],
            ranking: [Ranking::Total, Ranking::Average, Ranking::Rows][rng.below(3) as usize],
        }
    }

    fn run(&self) -> Report<'a> {
        let mut selected: Vec<u32> = (0..ROWS as u32).collect();
        for filter in &self.filters {
            filter.narrow(&mut selected);
        }

        let [a, b] = self.group_by;
        let size_b = b.values.len();
        let mut rows = vec![0; a.values.len() * size_b];
        let mut totals = vec![0; rows.len()];
        for &row in &selected {
            let row = row as usize;
            let group = usize::from(a.codes[row]) * size_b + usize::from(b.codes[row]);
            rows[group] += 1;
            totals[group] += i64::from(self.measure[row]);
        }

        let mut groups = 0;
        let mut top: Vec<Group> = Vec::new();
        for (g, (&rows, &total)) in rows.iter().zip(&totals).enumerate() {
            if rows == 0 {
                continue;
            }
            groups += 1;
            if rows < MIN_GROUP_ROWS {
                continue;
            }
            let labels = [a.values[g / size_b].as_str(), b.values[g % size_b].as_str()];
            let group = Group { labels, rows, total, average: total as f64 / f64::from(rows) };
            let mut at = top.len();
            while at > 0 && top[at - 1].value(self.ranking) < group.value(self.ranking) {
                at -= 1;
            }
            if at < TOP {
                top.insert(at, group);
                top.truncate(TOP);
            }
        }
        Report { selected: selected.len(), groups, top }
    }
}

fn main() {
    let plays = Plays::generate();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..QUERIES {
            let report = Query::draw(&mut rng, &plays).run();
            hash.add(report.selected as u32);
            hash.add(report.groups);
            for group in report.top {
                for label in group.labels {
                    hash.add_string(label);
                }
                hash.add(group.rows);
                hash.add_int(group.total);
                hash.add_float(group.average);
            }
        }
        hash.value()
    });
}
