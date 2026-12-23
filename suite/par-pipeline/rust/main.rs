use std::sync::mpsc::sync_channel;
use std::thread;

use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

mod stages;

use stages::{Tables, Totals, parse_block};

const SCREENS: u32 = 5000;
const CAMPAIGNS: u32 = 400;
const LOG_BLOCKS: u32 = 600;
const BLOCK_LINES: u32 = 500;
const ROUND_BLOCKS: u32 = 240;
const ENRICHERS: usize = 2;
const QUEUE: usize = 4;

fn campaign_name(n: u32) -> String {
    format!("cmp-{n:03}")
}

fn sign(screen: &str, campaign: &str, time: u32, shown_ms: u32) -> u32 {
    let mut hash = Hash::default();
    hash.add_string(screen);
    hash.add_string(campaign);
    hash.add(time);
    hash.add(shown_ms);
    hash.value()
}

fn format_signature(signature: u32) -> String {
    format!("{signature:08x}")
}

fn make_line(rng: &mut Rng, screens: &[Screen], time: &mut u32) -> String {
    *time += rng.below(6);
    let u = rng.float();
    let mut screen = screens[(u * u * f64::from(SCREENS)) as usize].code.as_str();
    let campaign = campaign_name(rng.below(CAMPAIGNS));
    let shown_ms = 1000 + rng.below(14_000);
    let status = if rng.below(50) == 0 { "failed" } else { "ok" };
    let damage = rng.below(60);
    if damage == 2 {
        screen = "SCR-999999";
    }
    let mut signature = sign(screen, &campaign, *time, shown_ms);
    if damage == 1 {
        signature ^= 1;
    }
    let mut line = format!("{time}|{screen}|{campaign}|{shown_ms}|{status}|{}", format_signature(signature));
    if damage == 0 {
        line.truncate(rng.below(line.len() as u32) as usize);
    }
    line
}

/// Blocks of lines, as text.
fn make_log(screens: &[Screen]) -> Vec<String> {
    let mut rng = Rng::new(3);
    let mut time = 1_790_000_000;
    let mut make_block = || {
        let lines: Vec<String> = (0..BLOCK_LINES).map(|_| make_line(&mut rng, screens, &mut time)).collect();
        lines.join("\n")
    };
    (0..LOG_BLOCKS).map(|_| make_block()).collect()
}

/// `blocks` are texts with their numbers.
fn run_pipeline<'a>(blocks: impl Iterator<Item = (u32, &'a str)> + Send, tables: &'a Tables) -> Totals<'a> {
    thread::scope(|scope| {
        let (to_aggregator, enriched) = sync_channel(QUEUE);
        let mut to_enrichers = Vec::new();
        for _ in 0..ENRICHERS {
            let (to_enricher, parsed) = sync_channel(QUEUE);
            to_enrichers.push(to_enricher);
            let to_aggregator = to_aggregator.clone();
            scope.spawn(move || {
                for batch in parsed {
                    to_aggregator.send(tables.enrich(batch)).expect("the aggregator takes every batch");
                }
            });
        }
        // The queue closes when the enrichers have dropped their senders.
        drop(to_aggregator);
        scope.spawn(move || {
            for ((block, text), to_enricher) in blocks.zip(to_enrichers.iter().cycle()) {
                to_enricher.send(parse_block(text, block)).expect("the enrichers take every batch");
            }
        });
        let aggregator = scope.spawn(move || {
            let mut totals = Totals::default();
            for batch in enriched {
                totals.add(batch);
            }
            totals
        });
        aggregator.join().expect("adding up does not panic")
    })
}

fn main() {
    let screens = make_pool(SCREENS, 1);
    let log = make_log(&screens);
    let tables = Tables::new(&screens);

    run(|i| {
        let first = Rng::new(i).below(LOG_BLOCKS - ROUND_BLOCKS + 1);
        let blocks = (first..first + ROUND_BLOCKS).map(|block| (block, log[block as usize].as_str()));
        let Totals { rejects, places, campaigns } = run_pipeline(blocks, &tables);

        let mut hash = Hash::default();
        for n in [rejects.unreadable, rejects.forged, rejects.unknown] {
            hash.add(n);
        }
        let mut places: Vec<_> = places.into_iter().collect();
        places.sort_unstable_by(|(a, _), (b, _)| a.cmp(b));
        for (key, place) in places {
            hash.add_string(&key);
            for n in [place.plays, place.qualified, place.impressions, place.revenue_cents] {
                hash.add(n);
            }
        }
        let mut campaigns: Vec<_> = campaigns.into_iter().collect();
        campaigns.sort_unstable_by_key(|&(name, _)| name);
        for (name, campaign) in campaigns {
            hash.add_string(name);
            hash.add_string(campaign.advertiser);
            for n in [campaign.plays, campaign.revenue_cents, campaign.screens.len() as u32, campaign.last.id] {
                hash.add(n);
            }
            hash.add_string(campaign.last.screen);
        }
        hash.value()
    });
}
