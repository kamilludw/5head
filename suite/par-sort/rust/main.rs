use std::cmp::Reverse;
use std::collections::HashMap;
use std::thread;

use lib::{Hash, Rng, run};

const RECORDS: u32 = 240_000;
const THREADS: usize = 4;
const BLOCK: usize = 40_000;

struct PlayRecord {
    id: u32,
    screen: String,
    campaign: String,
    price_cents: u32,
    impressions: u32,
    played_at: u32,
}

impl PlayRecord {
    /// Records are sorted by this.
    fn rank(&self) -> (Reverse<u32>, u32, u32) {
        (Reverse(self.price_cents), self.played_at, self.id)
    }
}

#[derive(Default)]
struct Totals {
    plays: u32,
    impressions: u32,
    revenue_cents: u32,
}

impl Totals {
    fn add(&mut self, more: &Totals) {
        self.plays += more.plays;
        self.impressions += more.impressions;
        self.revenue_cents += more.revenue_cents;
    }
}

struct SortedBlock<'a> {
    records: Vec<&'a PlayRecord>,
    totals: HashMap<&'a str, Totals>,
}

fn make_records(rng: &mut Rng) -> Vec<PlayRecord> {
    (1..=RECORDS)
        .map(|id| {
            let screen = format!("SCR-{:06}", rng.below(20_000));
            let u = rng.float();
            PlayRecord {
                id,
                screen,
                campaign: format!("cmp-{:03}", (u * u * 500.0) as u32),
                price_cents: 50 + rng.below(2000),
                impressions: 1 + rng.below(400),
                played_at: 1_790_000_000 + rng.below(604_800),
            }
        })
        .collect()
}

fn sort_block(block: &[PlayRecord]) -> SortedBlock<'_> {
    let mut records: Vec<&PlayRecord> = block.iter().collect();
    records.sort_unstable_by_key(|record| record.rank());
    let mut totals: HashMap<&str, Totals> = HashMap::new();
    for record in &records {
        let more = Totals { plays: 1, impressions: record.impressions, revenue_cents: record.price_cents };
        totals.entry(&record.campaign).or_default().add(&more);
    }
    SortedBlock { records, totals }
}

fn merge<'a>(blocks: &[SortedBlock<'a>]) -> Vec<&'a PlayRecord> {
    let mut rests: Vec<&[&PlayRecord]> = blocks.iter().map(|block| &block.records[..]).collect();
    let mut merged = Vec::new();
    while let Some(rest) = rests.iter_mut().filter(|rest| !rest.is_empty()).min_by_key(|rest| rest[0].rank()) {
        merged.push(rest[0]);
        *rest = &rest[1..];
    }
    merged
}

fn main() {
    let records = make_records(&mut Rng::new(1));

    run(|i| {
        let start = Rng::new(i).below(RECORDS - (THREADS * BLOCK) as u32 + 1) as usize;
        let blocks: Vec<SortedBlock> = thread::scope(|scope| {
            let chunks = records[start..start + THREADS * BLOCK].chunks(BLOCK);
            let threads: Vec<_> = chunks.map(|block| scope.spawn(|| sort_block(block))).collect();
            threads.into_iter().map(|thread| thread.join().expect("sorting does not panic")).collect()
        });
        let merged = merge(&blocks);
        let mut totals: HashMap<&str, Totals> = HashMap::new();
        for block in &blocks {
            for (campaign, sum) in &block.totals {
                totals.entry(campaign).or_default().add(sum);
            }
        }

        let mut hash = Hash::default();
        for record in &merged {
            hash.add(record.id);
        }
        for record in &merged[..1000] {
            hash.add_string(&record.screen);
            hash.add_string(&record.campaign);
        }
        let mut totals: Vec<(&str, Totals)> = totals.into_iter().collect();
        totals.sort_unstable_by_key(|&(campaign, _)| campaign);
        for (campaign, sum) in totals {
            hash.add_string(campaign);
            for n in [sum.plays, sum.impressions, sum.revenue_cents] {
                hash.add(n);
            }
        }
        hash.value()
    });
}
