use std::collections::HashMap;

use lib::pool::{CATEGORY_COUNT, COUNTRIES, Screen, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const FLIGHT_DAYS: u32 = 28;
const CAMPAIGNS: usize = 120;
const GAIN: f64 = 2.0;
const MAX_CORRECTION: f64 = 0.2;
const MIN_RATE: f64 = 0.25;
const MAX_RATE: f64 = 4.0;

/// What a screen is expected to deliver, by hour of the week and by day of the week.
struct Forecast {
    hours: Vec<i32>,
    days: Vec<i32>,
}

struct Campaign {
    countries: [&'static str; 3],
    category: u32,
    first_day: u32,
    last_day: u32,
    goal: u32,
    served: u32,
    /// The fields below are set by the daily replan.
    aim: f64,
    served_today: u32,
    /// Forecast for today of the screens it can use.
    reachable: i32,
    rate: f64,
}

/// What a campaign, given by its index, wants from one screen today.
struct Line {
    campaign: usize,
    quota: f64,
    asked: f64,
}

/// Other buyers take `taken` of a country's impressions before hour `until`.
struct Spike {
    until: u32,
    taken: f64,
}

impl Forecast {
    fn of(screen: &Screen) -> Self {
        let hours = hourly_impressions(screen);
        let days = hours.chunks(24).map(|day| day.iter().sum()).collect();
        Self { hours, days }
    }
}

impl Campaign {
    fn draw(rng: &mut Rng, pool: &[Screen], forecasts: &[Forecast]) -> Self {
        let countries = std::array::from_fn(|_| COUNTRIES[rng.below(12) as usize]);
        let category = rng.below(CATEGORY_COUNT);
        let first_day = rng.below(FLIGHT_DAYS - 6);
        let last_day = first_day + 6 + rng.below(FLIGHT_DAYS - 6 - first_day);
        let percent = 1 + rng.below(8);
        let mut campaign = Self {
            countries,
            category,
            first_day,
            last_day,
            goal: 0,
            served: 0,
            aim: 0.0,
            served_today: 0,
            reachable: 0,
            rate: 1.0,
        };
        let mut supply = 0;
        for (screen, forecast) in pool.iter().zip(forecasts) {
            if !campaign.may_run(screen) {
                continue;
            }
            for day in first_day..=last_day {
                supply += forecast.days[day as usize % 7] as u64;
            }
        }
        campaign.goal = (supply * u64::from(percent) / 100) as u32;
        campaign
    }

    fn may_run(&self, screen: &Screen) -> bool {
        self.countries.contains(&screen.country.as_str()) && (screen.blocked_categories >> self.category) & 1 == 0
    }

    fn is_in_flight(&self, day: u32) -> bool {
        (self.first_day..=self.last_day).contains(&day)
    }
}

struct Network<'a> {
    pool: &'a [Screen],
    forecasts: &'a [Forecast],
    campaigns: Vec<Campaign>,
    /// Indexes of the campaigns that may run on each screen.
    eligible: Vec<Vec<usize>>,
    lines: Vec<Vec<Line>>,
    /// First hour at which each screen is up again.
    down_until: Vec<u32>,
    spikes: HashMap<&'static str, Spike>,
}

impl<'a> Network<'a> {
    fn new(pool: &'a [Screen], forecasts: &'a [Forecast], campaigns: Vec<Campaign>) -> Self {
        let eligible = pool
            .iter()
            .map(|screen| (0..campaigns.len()).filter(|&c| campaigns[c].may_run(screen)).collect())
            .collect();
        let down_until = vec![0; pool.len()];
        Self { pool, forecasts, campaigns, eligible, lines: Vec::new(), down_until, spikes: HashMap::new() }
    }

    fn disturb(&mut self, rng: &mut Rng, hour: u32) {
        if rng.below(2) == 0 {
            let screen = rng.below(self.pool.len() as u32) as usize;
            self.down_until[screen] = hour + 4 + rng.below(60);
        }
        if rng.below(24) == 0 {
            let country = COUNTRIES[rng.below(12) as usize];
            let until = hour + 3 + rng.below(10);
            self.spikes.insert(country, Spike { until, taken: 0.4 + rng.float() * 0.5 });
        }
    }

    fn replan(&mut self, day: u32) {
        let weekday = day as usize % 7;
        for c in self.campaigns.iter_mut().filter(|c| c.is_in_flight(day)) {
            c.aim = f64::from(c.goal.saturating_sub(c.served)) / f64::from(c.last_day - day + 1);
            c.served_today = 0;
            c.reachable = 0;
            c.rate = 1.0;
        }
        self.lines.clear();
        for (s, eligible) in self.eligible.iter().enumerate() {
            let mut lines = Vec::new();
            if self.down_until[s] <= day * 24 {
                for &campaign in eligible {
                    let c = &mut self.campaigns[campaign];
                    if c.aim > 0.0 && c.is_in_flight(day) {
                        lines.push(Line { campaign, quota: 0.0, asked: 0.0 });
                        c.reachable += self.forecasts[s].days[weekday];
                    }
                }
            }
            self.lines.push(lines);
        }
        for (lines, forecast) in self.lines.iter_mut().zip(self.forecasts) {
            for line in lines {
                let c = &self.campaigns[line.campaign];
                line.quota = c.aim * f64::from(forecast.days[weekday]) / f64::from(c.reachable);
            }
        }
    }

    fn serve(&mut self, hour: u32) {
        for (s, lines) in self.lines.iter_mut().enumerate() {
            let forecast = &self.forecasts[s];
            let expected = f64::from(forecast.hours[hour as usize % 168]);
            if expected == 0.0 || lines.is_empty() || self.down_until[s] > hour {
                continue;
            }
            let supply = match self.spikes.get(self.pool[s].country.as_str()) {
                Some(spike) if spike.until > hour => (expected * (1.0 - spike.taken)).floor(),
                _ => expected,
            };
            let share_of_day = expected / f64::from(forecast.days[hour as usize / 24 % 7]);
            let mut asked = 0.0;
            for line in lines.iter_mut() {
                line.asked = line.quota * share_of_day * self.campaigns[line.campaign].rate;
                asked += line.asked;
            }
            let scale = if asked > supply { supply / asked } else { 1.0 };
            for line in lines.iter() {
                self.campaigns[line.campaign].served_today += (line.asked * scale) as u32;
            }
        }
    }

    fn steer(&mut self, day: u32, share_of_day: f64) {
        for c in self.campaigns.iter_mut().filter(|c| c.aim > 0.0 && c.is_in_flight(day)) {
            let behind = (c.aim * share_of_day - f64::from(c.served_today)) / c.aim;
            let correction = (GAIN * behind).clamp(-MAX_CORRECTION, MAX_CORRECTION);
            c.rate = (c.rate * (1.0 + correction)).clamp(MIN_RATE, MAX_RATE);
        }
    }
}

fn main() {
    let pool = make_pool(650, 4);
    let forecasts: Vec<Forecast> = pool.iter().map(Forecast::of).collect();
    let network_forecast: Vec<i32> = (0..168).map(|hour| forecasts.iter().map(|f| f.hours[hour]).sum()).collect();

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        let campaigns = (0..CAMPAIGNS).map(|_| Campaign::draw(&mut rng, &pool, &forecasts)).collect();
        let mut network = Network::new(&pool, &forecasts, campaigns);
        for day in 0..FLIGHT_DAYS {
            network.replan(day);
            let today = network_forecast.chunks(24).nth(day as usize % 7).expect("the forecast covers a week");
            let whole_day: i32 = today.iter().sum();
            let mut so_far = 0;
            for (hour, expected) in (day * 24..).zip(today) {
                network.disturb(&mut rng, hour);
                network.serve(hour);
                so_far += expected;
                network.steer(day, f64::from(so_far) / f64::from(whole_day));
            }
            for c in network.campaigns.iter_mut().filter(|c| c.is_in_flight(day)) {
                c.served += c.served_today;
                hash.add(c.served);
                hash.add_float(c.rate);
            }
        }
        for c in &network.campaigns {
            hash.add(c.goal);
            hash.add(c.goal.saturating_sub(c.served));
        }
        hash.value()
    });
}
