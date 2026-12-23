use std::ops::Range;

use lib::pool::{COUNTRIES, Screen, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: usize = 3000;
const DAYS: usize = 42;
const HOURS: usize = DAYS * 24;
const WEEK: usize = 168;
const EVENTS: usize = 3000;

/// Bit 0 is Monday.
const WEEKDAYS: [u32; 4] = [0b111_1111, 0b111_1111, 0b001_1111, 0b110_0000];
const DAYPARTS: [Range<usize>; 6] = [6..10, 10..16, 16..20, 20..24, 6..20, 0..24];

struct Request<'a> {
    screens: &'a [usize],
    days: Vec<usize>,
    daypart: Range<usize>,
    share: u8,
}

struct Conflict {
    screen: usize,
    hour: usize,
}

struct Availability {
    lowest_free: u8,
    free_impressions: u64,
    free_screens: u32,
}

struct Inventory {
    pool: Vec<Screen>,
    /// Impressions, one row of `WEEK` per screen.
    expected: Vec<i32>,
    by_country: Vec<Vec<usize>>,
}

impl Inventory {
    fn new() -> Self {
        let pool = make_pool(SCREENS as u32, 5);
        let expected = pool.iter().flat_map(hourly_impressions).collect();
        let by_country =
            COUNTRIES.iter().map(|country| (0..SCREENS).filter(|&i| pool[i].country == *country).collect()).collect();
        Self { pool, expected, by_country }
    }

    /// The hours of the daypart in which the screen is open; may be empty.
    fn open_hours(&self, screen: usize, daypart: &Range<usize>) -> Range<usize> {
        let s = &self.pool[screen];
        let from = daypart.start.max(s.open_hour as usize);
        from..daypart.end.min(s.close_hour as usize).max(from)
    }

    fn draw_request(&self, rng: &mut Rng) -> Request<'_> {
        let mut below = |n: usize| rng.below(n as u32) as usize;
        let candidates = &self.by_country[below(12)];
        let count = (20 + below(100)).min(candidates.len());
        let first = below(candidates.len() - count + 1);
        let first_day = below(DAYS);
        let day_count = 1 + below((DAYS - first_day).min(28));
        let weekdays = WEEKDAYS[below(4)];
        Request {
            screens: &candidates[first..first + count],
            days: (first_day..first_day + day_count).filter(|day| (weekdays >> (day % 7)) & 1 == 1).collect(),
            daypart: DAYPARTS[below(6)].clone(),
            share: 5 * (1 + below(8) as u8),
        }
    }
}

struct Calendar<'a> {
    inventory: &'a Inventory,
    /// Percent, one row of `HOURS` per screen.
    free: Vec<u8>,
}

fn shift(hours: &Range<usize>, by: usize) -> Range<usize> {
    hours.start + by..hours.end + by
}

impl<'a> Calendar<'a> {
    fn new(inventory: &'a Inventory) -> Self {
        Self { inventory, free: vec![100; SCREENS * HOURS] }
    }

    /// All or nothing: fails with what is in the way.
    fn hold(&mut self, request: &Request) -> Result<(), Conflict> {
        if let Some(conflict) = self.find_conflict(request) {
            return Err(conflict);
        }
        self.change(request, |free| free - request.share);
        Ok(())
    }

    fn release(&mut self, request: &Request) {
        self.change(request, |free| free + request.share);
    }

    fn query(&self, request: &Request) -> Availability {
        let mut lowest_free = 100;
        let mut weighted = 0;
        let mut free_screens = 0;
        for &screen in request.screens {
            let hours = self.inventory.open_hours(screen, &request.daypart);
            let mut lowest = 100;
            for day in &request.days {
                let free = &self.free[shift(&hours, screen * HOURS + day * 24)];
                let expected = &self.inventory.expected[shift(&hours, screen * WEEK + day % 7 * 24)];
                for (&share, &impressions) in free.iter().zip(expected) {
                    lowest = lowest.min(share);
                    weighted += impressions as u64 * u64::from(share);
                }
            }
            lowest_free = lowest_free.min(lowest);
            if lowest >= request.share {
                free_screens += 1;
            }
        }
        Availability { lowest_free, free_impressions: weighted / 100, free_screens }
    }

    fn free_by_screen(&self) -> impl Iterator<Item = u32> {
        self.free.chunks(HOURS).map(|row| row.iter().map(|&share| u32::from(share)).sum())
    }

    fn find_conflict(&self, request: &Request) -> Option<Conflict> {
        for &screen in request.screens {
            let hours = self.inventory.open_hours(screen, &request.daypart);
            for day in &request.days {
                let free = &self.free[shift(&hours, screen * HOURS + day * 24)];
                if let Some(at) = free.iter().position(|&share| share < request.share) {
                    return Some(Conflict { screen, hour: day * 24 + hours.start + at });
                }
            }
        }
        None
    }

    fn change(&mut self, request: &Request, update: impl Fn(u8) -> u8) {
        for &screen in request.screens {
            let hours = self.inventory.open_hours(screen, &request.daypart);
            for day in &request.days {
                for free in &mut self.free[shift(&hours, screen * HOURS + day * 24)] {
                    *free = update(*free);
                }
            }
        }
    }
}

fn main() {
    let inventory = Inventory::new();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        let mut calendar = Calendar::new(&inventory);
        let mut holds: Vec<Request> = Vec::new();
        for _ in 0..EVENTS {
            match rng.below(10) {
                0..5 => {
                    let request = inventory.draw_request(&mut rng);
                    match calendar.hold(&request) {
                        Ok(()) => {
                            holds.push(request);
                            hash.add(0);
                        }
                        Err(conflict) => {
                            hash.add(1);
                            hash.add(conflict.screen as u32);
                            hash.add(conflict.hour as u32);
                        }
                    }
                }
                5..7 => {
                    if holds.is_empty() {
                        continue;
                    }
                    let at = rng.below(holds.len() as u32);
                    calendar.release(&holds.swap_remove(at as usize));
                    hash.add(at);
                }
                _ => {
                    let answer = calendar.query(&inventory.draw_request(&mut rng));
                    hash.add(u32::from(answer.lowest_free));
                    hash.add(answer.free_impressions as u32);
                    hash.add((answer.free_impressions >> 32) as u32);
                    hash.add(answer.free_screens);
                }
            }
        }
        hash.add(holds.len() as u32);
        for free in calendar.free_by_screen() {
            hash.add(free);
        }
        hash.value()
    });
}
