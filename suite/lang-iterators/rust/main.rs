use std::iter;

use lib::{Hash, Rng, run};

const QUERIES: usize = 400;
const AUDIENCE: u32 = 4000;
const SCREENS: u32 = 250;
const FAR: u32 = 1_000_000;

/// The one stage that the standard library lacks: `Iterator::array_chunks` is not stable.
fn chunk<I: Iterator>(mut source: I, size: usize) -> impl Iterator<Item = Vec<I::Item>> {
    iter::from_fn(move || {
        let items: Vec<_> = source.by_ref().take(size).collect();
        (!items.is_empty()).then_some(items)
    })
}

/// A scrambled number.
fn mix(seed: u32, n: u32) -> u32 {
    let h = (n ^ seed).wrapping_mul(0x9e37_79b1);
    h ^ (h >> 15)
}

fn roll(total: u32, n: u32) -> u32 {
    total.wrapping_mul(31).wrapping_add(n)
}

fn audience_blocks(seed: u32, first: u32, size: usize) -> u32 {
    let audience = (first..first + AUDIENCE).map(|n| mix(seed, n)).filter(|h| h % 10 < 7).map(|h| h % 1000);
    chunk(audience, size).map(|block| block.iter().sum()).fold(0, roll)
}

fn open_hours(seed: u32) -> u32 {
    (0..SCREENS)
        .flat_map(|screen| (5 + screen % 4..20 + screen % 5).map(move |hour| mix(seed, screen * 24 + hour) % 500))
        .filter(|&audience| audience >= 50)
        .sum()
}

fn bids_in_window(seed: u32, first: u32, end: u32) -> u32 {
    let times = (0..FAR).map(|n| n * 50 + mix(seed, n) % 50).take_while(|&time| time < end);
    let bids = (first..first + FAR).map(|n| 100 + mix(seed, n) % 900);
    times.zip(bids).filter(|(time, bid)| (time + bid) % 3 != 0).fold(0, |total, (time, bid)| roll(total, time ^ bid))
}

fn main() {
    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..QUERIES {
            let seed = rng.next_u32();
            let first = rng.below(1_000_000);
            let size = 8 + rng.below(17) as usize;
            let end = 50_000 + rng.below(100_000);
            hash.add(audience_blocks(seed, first, size));
            hash.add(open_hours(seed));
            hash.add(bids_in_window(seed, first, end));
        }
        hash.value()
    });
}
