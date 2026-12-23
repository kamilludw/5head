use std::collections::HashMap;

use lib::{Hash, Rng, run};

const CAPACITY: usize = 400_000;
const KEYS: f64 = 1_000_000.0;

struct Profile {
    segments: Vec<u32>,
    bid_cents: u32,
    seen_at: u32,
}

/// `newer` and `older` are slots in `Cache::entries`.
struct Entry {
    key: u32,
    value: Profile,
    expires_at: u32,
    newer: Option<usize>,
    older: Option<usize>,
}

#[derive(Default)]
struct Cache {
    hits: u32,
    misses: u32,
    expired: u32,
    evicted: u32,
    capacity: usize,
    slots: HashMap<u32, usize>,
    entries: Vec<Entry>,
    /// Slots to reuse. Each keeps its old entry until then.
    free: Vec<usize>,
    newest: Option<usize>,
    oldest: Option<usize>,
}

impl Cache {
    fn new(capacity: usize) -> Self {
        Self { capacity, ..Self::default() }
    }

    fn get(&mut self, key: u32, now: u32) -> Option<&Profile> {
        let Some(&slot) = self.slots.get(&key) else {
            self.misses += 1;
            return None;
        };
        if self.entries[slot].expires_at <= now {
            self.remove(slot);
            self.expired += 1;
            self.misses += 1;
            return None;
        }
        self.hits += 1;
        self.unlink(slot);
        self.link_newest(slot);
        Some(&self.entries[slot].value)
    }

    fn put(&mut self, key: u32, value: Profile, expires_at: u32) {
        if let Some(&slot) = self.slots.get(&key) {
            self.entries[slot].value = value;
            self.entries[slot].expires_at = expires_at;
            self.unlink(slot);
            self.link_newest(slot);
            return;
        }
        let entry = Entry { key, value, expires_at, newer: None, older: None };
        let slot = match self.free.pop() {
            Some(slot) => {
                self.entries[slot] = entry;
                slot
            }
            None => {
                self.entries.push(entry);
                self.entries.len() - 1
            }
        };
        self.slots.insert(key, slot);
        self.link_newest(slot);
        if self.slots.len() > self.capacity
            && let Some(oldest) = self.oldest
        {
            self.remove(oldest);
            self.evicted += 1;
        }
    }

    fn delete(&mut self, key: u32) {
        if let Some(&slot) = self.slots.get(&key) {
            self.remove(slot);
        }
    }

    /// Removes what has expired among the `limit` oldest entries.
    fn sweep(&mut self, now: u32, limit: usize) {
        let mut next = self.oldest;
        for _ in 0..limit {
            let Some(slot) = next else { break };
            next = self.entries[slot].newer;
            if self.entries[slot].expires_at <= now {
                self.remove(slot);
                self.expired += 1;
            }
        }
    }

    fn newest_keys(&self, limit: usize) -> Vec<u32> {
        let slots = std::iter::successors(self.newest, |&slot| self.entries[slot].older);
        slots.take(limit).map(|slot| self.entries[slot].key).collect()
    }

    fn remove(&mut self, slot: usize) {
        self.slots.remove(&self.entries[slot].key);
        self.unlink(slot);
        self.free.push(slot);
    }

    fn unlink(&mut self, slot: usize) {
        let Entry { newer, older, .. } = self.entries[slot];
        match newer {
            Some(newer) => self.entries[newer].older = older,
            None => self.newest = older,
        }
        match older {
            Some(older) => self.entries[older].newer = newer,
            None => self.oldest = newer,
        }
    }

    fn link_newest(&mut self, slot: usize) {
        self.entries[slot].newer = None;
        self.entries[slot].older = self.newest;
        match self.newest {
            Some(newest) => self.entries[newest].newer = Some(slot),
            None => self.oldest = Some(slot),
        }
        self.newest = Some(slot);
    }
}

fn draw_key(rng: &mut Rng) -> u32 {
    let u = rng.float();
    (u * u * KEYS) as u32
}

fn draw_profile(rng: &mut Rng, now: u32) -> Profile {
    let count = rng.below(4) + 2;
    Profile { segments: (0..count).map(|_| rng.below(5000)).collect(), bid_cents: rng.below(2000), seen_at: now }
}

fn put_new(cache: &mut Cache, rng: &mut Rng, key: u32, now: u32) {
    let profile = draw_profile(rng, now);
    cache.put(key, profile, now + 50_000 + rng.below(1_000_000));
}

fn main() {
    let mut cache = Cache::new(CAPACITY);
    let mut now = 0;
    let mut setup = Rng::new(1);
    for _ in 0..600_000 {
        now += 1;
        let key = draw_key(&mut setup);
        put_new(&mut cache, &mut setup, key, now);
    }

    run(|i| {
        let mut rng = Rng::new(i + 100);
        let mut hash = Hash::default();
        for n in 1..=100_000 {
            now += 1;
            let key = draw_key(&mut rng);
            match rng.below(20) {
                0..14 => match cache.get(key, now) {
                    Some(profile) => {
                        hash.add(profile.bid_cents);
                        hash.add(profile.seen_at);
                        for &segment in &profile.segments {
                            hash.add(segment);
                        }
                    }
                    None => put_new(&mut cache, &mut rng, key, now),
                },
                14..19 => put_new(&mut cache, &mut rng, key, now),
                _ => cache.delete(key),
            }
            if n % 10_000 == 0 {
                cache.sweep(now, 5000);
            }
        }
        for n in [cache.slots.len() as u32, cache.hits, cache.misses, cache.expired, cache.evicted] {
            hash.add(n);
        }
        for key in cache.newest_keys(1000) {
            hash.add(key);
        }
        hash.value()
    });
}
