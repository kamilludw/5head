use std::collections::{HashMap, VecDeque};

use lib::{Hash, Rng, run};

const DEVICES: usize = 2000;
const CAMPAIGNS: usize = 60;
const REQUESTS: usize = 100_000;

const HOUR: i32 = 3600;
const DAY: i32 = 86_400;
const SWEEP_SECONDS: i32 = 7200;
const NONE: u32 = u32::MAX;

struct Campaign {
    per_hour: usize,
    per_day: usize,
    served: u32,
    refused_by_hour: u32,
    refused_by_day: u32,
}

enum Verdict {
    Free,
    Hour,
    Day,
}

/// When one campaign was shown to one device within the last day, oldest first.
#[derive(Default)]
struct Servings(VecDeque<i32>);

impl Servings {
    /// Forgets what is older than a day and returns how many that were.
    fn expire(&mut self, now: i32) -> usize {
        let before = self.0.len();
        while self.0.front().is_some_and(|&time| time <= now - DAY) {
            self.0.pop_front();
        }
        before - self.0.len()
    }

    fn count_last_hour(&self, now: i32) -> usize {
        self.0.iter().rev().take_while(|&&time| time > now - HOUR).count()
    }
}

#[derive(Default)]
struct Caps<'a> {
    devices: HashMap<&'a str, HashMap<usize, Servings>>,
}

struct Swept {
    dropped: usize,
    entries: usize,
}

impl<'a> Caps<'a> {
    fn check(&mut self, device: &str, id: usize, campaign: &Campaign, now: i32) -> Verdict {
        let Some(servings) = self.devices.get_mut(device).and_then(|campaigns| campaigns.get_mut(&id)) else {
            return Verdict::Free;
        };
        servings.expire(now);
        if servings.0.len() >= campaign.per_day {
            Verdict::Day
        } else if servings.count_last_hour(now) >= campaign.per_hour {
            Verdict::Hour
        } else {
            Verdict::Free
        }
    }

    fn add(&mut self, device: &'a str, id: usize, now: i32) {
        self.devices.entry(device).or_default().entry(id).or_default().0.push_back(now);
    }

    fn sweep(&mut self, now: i32) -> Swept {
        let mut swept = Swept { dropped: 0, entries: 0 };
        self.devices.retain(|_, campaigns| {
            campaigns.retain(|_, servings| {
                swept.dropped += servings.expire(now);
                !servings.0.is_empty()
            });
            swept.entries += campaigns.len();
            !campaigns.is_empty()
        });
        swept
    }
}

impl Campaign {
    fn draw(rng: &mut Rng) -> Self {
        let per_hour = 1 + rng.below(3) as usize;
        let per_day = per_hour + rng.below(6) as usize;
        Self { per_hour, per_day, served: 0, refused_by_hour: 0, refused_by_day: 0 }
    }
}

/// An index below `n`; low ones are more likely.
fn draw_skewed(rng: &mut Rng, n: usize) -> usize {
    let u = rng.float();
    (u * u * n as f64) as usize
}

/// Serves the first candidate that is under its caps.
fn serve<'a>(
    caps: &mut Caps<'a>,
    campaigns: &mut [Campaign],
    device: &'a str,
    candidates: &[usize],
    now: i32,
) -> Option<usize> {
    for &id in candidates {
        let campaign = &mut campaigns[id];
        match caps.check(device, id, campaign, now) {
            Verdict::Free => {
                caps.add(device, id, now);
                campaign.served += 1;
                return Some(id);
            }
            Verdict::Hour => campaign.refused_by_hour += 1,
            Verdict::Day => campaign.refused_by_day += 1,
        }
    }
    None
}

fn main() {
    let mut device_rng = Rng::new(31);
    let devices: Vec<String> =
        (0..DEVICES).map(|_| format!("{:08x}{:08x}", device_rng.next_u32(), device_rng.next_u32())).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut campaigns: Vec<Campaign> = (0..CAMPAIGNS).map(|_| Campaign::draw(&mut rng)).collect();
        let mut caps = Caps::default();
        let mut hash = Hash::default();
        let mut now = 0;
        let mut next_sweep = SWEEP_SECONDS;
        for _ in 0..REQUESTS {
            now += rng.below(5) as i32;
            let device = &devices[draw_skewed(&mut rng, DEVICES)];
            let count = 2 + rng.below(5);
            let candidates: Vec<usize> = (0..count).map(|_| draw_skewed(&mut rng, CAMPAIGNS)).collect();
            if now >= next_sweep {
                let swept = caps.sweep(now);
                hash.add(swept.dropped as u32);
                hash.add(caps.devices.len() as u32);
                hash.add(swept.entries as u32);
                next_sweep += SWEEP_SECONDS;
            }
            let served = serve(&mut caps, &mut campaigns, device, &candidates, now);
            hash.add(served.map_or(NONE, |id| id as u32));
        }
        for campaign in &campaigns {
            hash.add(campaign.served);
            hash.add(campaign.refused_by_hour);
            hash.add(campaign.refused_by_day);
        }
        hash.value()
    });
}
