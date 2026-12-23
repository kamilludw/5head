use std::collections::HashMap;

use lib::pool::{CITY_COUNT, Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};

const SEGMENTS_PER_CITY: usize = 20;
const SEGMENTS: usize = CITY_COUNT * SEGMENTS_PER_CITY;

/// What a package can be built from: a screen, its weekly price and the segments it reaches.
struct Offer {
    screen: Screen,
    cost_cents: u64,
    segments: Vec<usize>,
}

struct Brief {
    budget_cents: u64,
    max_per_city: u32,
    category: u32,
    excluded_venue: &'static str,
    /// What reaching each segment is worth to this advertiser.
    segment_values: Vec<u64>,
}

#[derive(Default)]
struct Package {
    screen_ids: Vec<u32>,
    cost_cents: u64,
    value: u64,
    segments_covered: u32,
    evaluations: u32,
}

/// `value` was right when `round` screens had been chosen, and can only have fallen since.
#[derive(Clone, Copy)]
struct Candidate<'a> {
    offer: &'a Offer,
    value: u64,
    round: usize,
}

impl Candidate<'_> {
    fn is_better_than(&self, other: &Candidate) -> bool {
        let left = self.value * other.offer.cost_cents;
        let right = other.value * self.offer.cost_cents;
        if left != right { left > right } else { self.offer.screen.id < other.offer.screen.id }
    }
}

/// A binary heap with the best candidate on top.
struct CandidateHeap<'a> {
    items: Vec<Candidate<'a>>,
}

impl<'a> CandidateHeap<'a> {
    fn new(items: Vec<Candidate<'a>>) -> Self {
        let mut heap = Self { items };
        for i in (0..heap.items.len() / 2).rev() {
            heap.sift_down(i);
        }
        heap
    }

    fn push(&mut self, item: Candidate<'a>) {
        let mut i = self.items.len();
        self.items.push(item);
        while i > 0 {
            let parent = (i - 1) / 2;
            if !item.is_better_than(&self.items[parent]) {
                break;
            }
            self.items[i] = self.items[parent];
            i = parent;
        }
        self.items[i] = item;
    }

    fn pop(&mut self) -> Option<Candidate<'a>> {
        let last = self.items.pop()?;
        let Some(top) = self.items.first_mut() else {
            return Some(last);
        };
        let top = std::mem::replace(top, last);
        self.sift_down(0);
        Some(top)
    }

    fn sift_down(&mut self, mut i: usize) {
        let item = self.items[i];
        loop {
            let mut child = 2 * i + 1;
            if child >= self.items.len() {
                break;
            }
            if child + 1 < self.items.len() && self.items[child + 1].is_better_than(&self.items[child]) {
                child += 1;
            }
            if !self.items[child].is_better_than(&item) {
                break;
            }
            self.items[i] = self.items[child];
            i = child;
        }
        self.items[i] = item;
    }
}

impl Offer {
    fn value(&self, segment_values: &[u64]) -> u64 {
        self.segments.iter().map(|&segment| segment_values[segment]).sum()
    }
}

fn make_offers(pool: Vec<Screen>) -> Vec<Offer> {
    let mut cities: HashMap<String, usize> = HashMap::new();
    pool.into_iter()
        .map(|screen| {
            let next = cities.len();
            let city = *cities.entry(screen.city.clone()).or_insert(next);
            let mut rng = Rng::new(screen.id);
            let mut segments: Vec<usize> =
                (0..12).map(|_| city * SEGMENTS_PER_CITY + rng.below(SEGMENTS_PER_CITY as u32) as usize).collect();
            for _ in 0..24 + rng.below(24) {
                let u = rng.float();
                segments.push((u * u * SEGMENTS as f64) as usize);
            }
            segments.sort_unstable();
            segments.dedup();
            let cost_cents = 1 + u64::from(screen.floor_cents) * u64::from(screen.weekly_impressions) / 1000;
            Offer { screen, cost_cents, segments }
        })
        .collect()
}

fn draw_brief(rng: &mut Rng, people: &[u32]) -> Brief {
    Brief {
        budget_cents: u64::from(5 + rng.below(60)) * 5_000,
        max_per_city: 2 + rng.below(8),
        category: rng.below(24),
        excluded_venue: VENUES[rng.below(16) as usize],
        segment_values: people.iter().map(|n| u64::from(n * rng.below(4))).collect(),
    }
}

fn build_package(brief: &Brief, offers: &[Offer]) -> Package {
    let mut uncovered = brief.segment_values.clone();
    let candidates = offers
        .iter()
        .filter(|offer| {
            (offer.screen.blocked_categories >> brief.category) & 1 == 0 && offer.screen.venue != brief.excluded_venue
        })
        .map(|offer| Candidate { offer, value: offer.value(&uncovered), round: 0 })
        .collect();
    let mut heap = CandidateHeap::new(candidates);
    let mut chosen_per_city: HashMap<&str, u32> = HashMap::new();
    let mut package = Package::default();

    while let Some(Candidate { offer, value, round }) = heap.pop() {
        let in_city = chosen_per_city.entry(&offer.screen.city).or_default();
        if package.cost_cents + offer.cost_cents > brief.budget_cents || *in_city >= brief.max_per_city {
            continue;
        }
        if round < package.screen_ids.len() {
            let fresh = offer.value(&uncovered);
            package.evaluations += 1;
            if fresh > 0 {
                heap.push(Candidate { offer, value: fresh, round: package.screen_ids.len() });
            }
            continue;
        }
        package.screen_ids.push(offer.screen.id);
        package.cost_cents += offer.cost_cents;
        package.value += value;
        *in_city += 1;
        for &segment in &offer.segments {
            if uncovered[segment] > 0 {
                package.segments_covered += 1;
            }
            uncovered[segment] = 0;
        }
    }
    package
}

fn main() {
    let offers = make_offers(make_pool(5_000, 3));
    let mut people_rng = Rng::new(3);
    let people: Vec<u32> = (0..SEGMENTS).map(|_| 200 + people_rng.below(5000)).collect();

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..24 {
            let package = build_package(&draw_brief(&mut rng, &people), &offers);
            for &id in &package.screen_ids {
                hash.add(id);
            }
            hash.add(package.cost_cents as u32);
            hash.add(package.value as u32);
            hash.add(package.segments_covered);
            hash.add(package.evaluations);
        }
        hash.value()
    });
}
