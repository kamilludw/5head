use lib::math::exp;
use lib::{Hash, Rng, run};

const CAMPAIGNS: usize = 16;
const PATHS: usize = 1000;
const WEEKDAYS: [f64; 7] = [0.9, 0.95, 1.0, 1.05, 1.2, 1.1, 0.8];
const PERCENTILES: [usize; 3] = [10, 50, 90];

struct Campaign {
    days: u32,
    /// Ad breaks on offer on an average day.
    breaks: f64,
    win_rate: f64,
    outage_rate: f64,
    goal: u32,
    daily_cap: u32,
}

struct Path {
    /// Plays delivered by the end of each week.
    weekly: Vec<u32>,
    /// The day on which the goal was reached, from 1.
    finished_on: Option<u32>,
}

struct Forecast {
    weekly_percentiles: Vec<[u32; 3]>,
    on_goal: u32,
    finishing_days: u32,
    mean: f64,
    deviation: f64,
}

impl Campaign {
    fn draw(rng: &mut Rng) -> Self {
        let days = 7 * (1 + rng.below(4));
        let breaks = 6.0 + rng.float() * 20.0;
        let win_rate = 0.2 + rng.float() * 0.4;
        let outage_rate = rng.float() * 0.05;
        let ambition = 0.8 + rng.float() * 0.3;
        let goal = (f64::from(days) * breaks * win_rate * ambition) as u32;
        let daily_cap = (f64::from(goal) * 1.5 / f64::from(days)).ceil() as u32;
        Self { days, breaks, win_rate, outage_rate, goal, daily_cap }
    }

    fn simulate(&self, rng: &mut Rng) -> Path {
        let demand = 0.75 + rng.float() * 0.5;
        let mut weekly = Vec::new();
        let mut finished_on = None;
        let mut delivered = 0;
        for day in 0..self.days {
            if delivered < self.goal {
                let outage = rng.float() < self.outage_rate;
                let mean = self.breaks * WEEKDAYS[day as usize % 7] * demand;
                let offered = poisson(rng, if outage { mean * 0.25 } else { mean });
                let is_behind = delivered * self.days < self.goal * day;
                let rate = if is_behind { (self.win_rate * 1.3).min(0.95) } else { self.win_rate };
                delivered += binomial(rng, offered, rate).min(self.daily_cap).min(self.goal - delivered);
                if delivered == self.goal {
                    finished_on = Some(day + 1);
                }
            }
            if day % 7 == 6 {
                weekly.push(delivered);
            }
        }
        Path { weekly, finished_on }
    }

    fn forecast(&self, rng: &mut Rng) -> Forecast {
        let paths: Vec<Path> = (0..PATHS).map(|_| self.simulate(rng)).collect();
        let weeks = self.days as usize / 7;
        let weekly_percentiles = (0..weeks)
            .map(|week| {
                let mut sorted: Vec<u32> = paths.iter().map(|path| path.weekly[week]).collect();
                sorted.sort_unstable();
                PERCENTILES.map(|percentile| sorted[PATHS * percentile / 100 - 1])
            })
            .collect();
        let plays: u32 = paths.iter().map(|path| path.weekly[weeks - 1]).sum();
        let mean = f64::from(plays) / PATHS as f64;
        let squares = paths.iter().fold(0.0, |sum, path| {
            let deviation = f64::from(path.weekly[weeks - 1]) - mean;
            sum + deviation * deviation
        });
        Forecast {
            weekly_percentiles,
            on_goal: paths.iter().filter(|path| path.finished_on.is_some()).count() as u32,
            finishing_days: paths.iter().filter_map(|path| path.finished_on).sum(),
            mean,
            deviation: (squares / PATHS as f64).sqrt(),
        }
    }
}

fn poisson(rng: &mut Rng, mean: f64) -> u32 {
    let limit = exp(-mean);
    let mut product = rng.float();
    let mut count = 0;
    while product > limit {
        product *= rng.float();
        count += 1;
    }
    count
}

fn power(base: f64, exponent: u32) -> f64 {
    let mut result = 1.0;
    let mut square = base;
    let mut n = exponent;
    while n > 0 {
        if n % 2 == 1 {
            result *= square;
        }
        square *= square;
        n /= 2;
    }
    result
}

/// The number of successes in `n` trials, by inversion.
fn binomial(rng: &mut Rng, n: u32, p: f64) -> u32 {
    let odds = p / (1.0 - p);
    let mut chance = power(1.0 - p, n);
    let mut u = rng.float();
    let mut successes = 0;
    while u > chance && successes < n {
        u -= chance;
        successes += 1;
        chance *= f64::from(n + 1) * odds / f64::from(successes) - odds;
    }
    successes
}

fn main() {
    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..CAMPAIGNS {
            let campaign = Campaign::draw(&mut rng);
            let forecast = campaign.forecast(&mut rng);
            hash.add(campaign.goal);
            for plays in forecast.weekly_percentiles.into_iter().flatten() {
                hash.add(plays);
            }
            hash.add(forecast.on_goal);
            hash.add(forecast.finishing_days);
            hash.add_float(forecast.mean);
            hash.add_float(forecast.deviation);
        }
        hash.value()
    });
}
