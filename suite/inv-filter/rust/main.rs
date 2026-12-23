use std::cmp::Reverse;
use std::collections::HashMap;

use lib::pool::{COUNTRIES, Screen, TAGS, VENUES, make_pool};
use lib::{Hash, Rng, run};

struct Query {
    country: &'static str,
    venue_a: &'static str,
    venue_b: &'static str,
    category: u32,
    max_floor: u32,
    min_impressions: u32,
    tag: &'static str,
    portrait: bool,
    page: usize,
}

impl Query {
    fn draw(rng: &mut Rng) -> Self {
        Self {
            country: COUNTRIES[rng.below(12) as usize],
            venue_a: VENUES[rng.below(16) as usize],
            venue_b: VENUES[rng.below(16) as usize],
            category: rng.below(24),
            max_floor: 500 + rng.below(1500),
            min_impressions: rng.below(100_000),
            tag: TAGS[rng.below(32) as usize],
            portrait: rng.below(2) == 1,
            page: rng.below(5) as usize,
        }
    }

    fn matches(&self, s: &Screen) -> bool {
        s.country != self.country
            && s.venue != self.venue_a
            && s.venue != self.venue_b
            && (s.blocked_categories >> self.category) & 1 == 0
            && s.floor_cents <= self.max_floor
            && s.weekly_impressions >= self.min_impressions
            && !s.tags.iter().any(|tag| tag == self.tag)
            && (!self.portrait || s.height > s.width)
    }
}

fn hash_facet(hash: &mut Hash, facet: HashMap<&str, u32>) {
    let mut entries: Vec<_> = facet.into_iter().collect();
    entries.sort_unstable();
    for (key, count) in entries {
        hash.add_string(key);
        hash.add(count);
    }
}

fn main() {
    let pool = make_pool(50_000, 1);

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..10 {
            let query = Query::draw(&mut rng);
            let mut found: Vec<&Screen> = pool.iter().filter(|s| query.matches(s)).collect();
            let mut countries: HashMap<&str, u32> = HashMap::new();
            let mut venues: HashMap<&str, u32> = HashMap::new();
            let mut cities: HashMap<&str, u32> = HashMap::new();
            for s in &found {
                *countries.entry(&s.country).or_default() += 1;
                *venues.entry(&s.venue).or_default() += 1;
                *cities.entry(&s.city).or_default() += 1;
            }
            found.sort_unstable_by_key(|s| (Reverse(s.weekly_impressions), s.id));

            hash.add(found.len() as u32);
            for facet in [countries, venues, cities] {
                hash_facet(&mut hash, facet);
            }
            for s in found.iter().skip(query.page * 50).take(50) {
                hash.add(s.id);
            }
        }
        hash.value()
    });
}
