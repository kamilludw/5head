use lib::{Hash, Rng, run};

const SCREENS: usize = 12_000;
const CAMPAIGNS: usize = 60;
const WINDOW_DAYS: i32 = 21;
/// From the start of the window to the Sunday of the change.
const DAYS_BEFORE_CHANGE: i32 = 13;
const MINUTES_PER_DAY: i32 = 1440;
const QUARTER: i32 = 15;
const MARCH: i32 = 3;
const OCTOBER: i32 = 10;

/// Minutes; `to` is exclusive. Whether they are local or UTC depends on where it is used.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Interval {
    from: i32,
    to: i32,
}

struct Zone {
    offset: i32,
    has_summer_time: bool,
}

const ZONES: [Zone; 6] = [
    Zone { offset: -60, has_summer_time: true },
    Zone { offset: 0, has_summer_time: true },
    Zone { offset: 60, has_summer_time: true },
    Zone { offset: 120, has_summer_time: true },
    Zone { offset: 0, has_summer_time: false },
    Zone { offset: 180, has_summer_time: false },
];

/// The day number of a date. Years start in March here, which puts the leap day last.
fn days_from_civil(year: i32, month: i32, day: i32) -> i32 {
    let year = if month > 2 { year } else { year - 1 };
    let months_since_march = (month + 9) % 12;
    let leap_days = year / 4 - year / 100 + year / 400;
    365 * year + leap_days + (153 * months_since_march + 2) / 5 + day - 1 - 719_468
}

/// The last Sunday of a month with 31 days.
fn last_sunday(year: i32, month: i32) -> i32 {
    let last = days_from_civil(year, month, 31);
    // 1970-01-01 was a Thursday.
    last - (last + 4) % 7
}

/// When summer time is in force in a year, in UTC.
fn summer_time(year: i32) -> Interval {
    Interval {
        from: last_sunday(year, MARCH) * MINUTES_PER_DAY + 60,
        to: last_sunday(year, OCTOBER) * MINUTES_PER_DAY + 60,
    }
}

impl Interval {
    fn contains(&self, minute: i32) -> bool {
        (self.from..self.to).contains(&minute)
    }

    /// Moves minutes of the day to a day.
    fn on_day(&self, day: i32) -> Self {
        Self { from: day * MINUTES_PER_DAY + self.from, to: day * MINUTES_PER_DAY + self.to }
    }
}

impl Zone {
    fn to_utc(&self, local: i32, summer: Interval) -> i32 {
        let standard = local - self.offset;
        if !self.has_summer_time {
            return standard;
        }
        let ahead = standard - 60;
        if summer.contains(ahead) {
            return ahead;
        }
        // Neither reading is right for a minute that the clocks skip.
        if summer.contains(standard) { summer.from } else { standard }
    }

    fn to_utc_intervals(&self, locals: &[Interval], summer: Interval) -> Vec<Interval> {
        let intervals = locals
            .iter()
            .map(|local| Interval { from: self.to_utc(local.from, summer), to: self.to_utc(local.to, summer) })
            .filter(|interval| interval.from < interval.to)
            .collect();
        normalise(intervals)
    }
}

/// Sorts the intervals and joins those that overlap or touch.
fn normalise(mut intervals: Vec<Interval>) -> Vec<Interval> {
    intervals.sort_unstable();
    let mut joined: Vec<Interval> = Vec::new();
    for interval in intervals {
        match joined.last_mut() {
            Some(last) if interval.from <= last.to => last.to = last.to.max(interval.to),
            _ => joined.push(interval),
        }
    }
    joined
}

fn subtract(intervals: &[Interval], holes: &[Interval]) -> Vec<Interval> {
    let mut rest = Vec::new();
    let mut h = 0;
    for &Interval { from, to } in intervals {
        let mut start = from;
        while h < holes.len() && holes[h].to <= start {
            h += 1;
        }
        for hole in holes[h..].iter().take_while(|hole| hole.from < to) {
            if start < hole.from {
                rest.push(Interval { from: start, to: hole.from });
            }
            start = hole.to;
        }
        if start < to {
            rest.push(Interval { from: start, to });
        }
    }
    rest
}

fn intersect(xs: &[Interval], ys: &[Interval]) -> Vec<Interval> {
    let mut common = Vec::new();
    let (mut x, mut y) = (0, 0);
    while x < xs.len() && y < ys.len() {
        let from = xs[x].from.max(ys[y].from);
        let to = xs[x].to.min(ys[y].to);
        if from < to {
            common.push(Interval { from, to });
        }
        if xs[x].to < ys[y].to {
            x += 1;
        } else {
            y += 1;
        }
    }
    common
}

struct Screen {
    zone: usize,
    /// Opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight.
    hours: [Vec<Interval>; 7],
}

impl Screen {
    fn draw(rng: &mut Rng) -> Self {
        let zone = rng.below(ZONES.len() as u32) as usize;
        let style = rng.below(5);
        let hours = std::array::from_fn(|_| {
            if style == 0 {
                return vec![Interval { from: 0, to: MINUTES_PER_DAY }];
            }
            if rng.below(8) == 0 {
                return Vec::new();
            }
            let from = QUARTER * (20 + rng.below(24) as i32);
            let to = QUARTER * (72 + rng.below(36) as i32);
            if style != 4 {
                return vec![Interval { from, to }];
            }
            let lunch = QUARTER * (48 + rng.below(8) as i32);
            let back = lunch + QUARTER * (1 + rng.below(6) as i32);
            vec![Interval { from, to: lunch }, Interval { from: back, to }]
        });
        Self { zone, hours }
    }

    fn availability(&self, exceptions: &[Interval], window_start: i32, summer: Interval) -> Vec<Interval> {
        let zone = &ZONES[self.zone];
        let locals: Vec<Interval> = (window_start..window_start + WINDOW_DAYS)
            .zip(self.hours.iter().cycle())
            .flat_map(|(day, periods)| periods.iter().map(move |period| period.on_day(day)))
            .collect();
        subtract(&zone.to_utc_intervals(&locals, summer), &zone.to_utc_intervals(exceptions, summer))
    }
}

struct Campaign {
    first_day: i32,
    /// Exclusive.
    end_day: i32,
    /// Bit 0 is Monday.
    weekdays: u32,
    dayparts: Vec<Interval>,
    /// It runs on every `step`th screen, from `offset` on.
    step: usize,
    offset: usize,
}

impl Campaign {
    fn draw(rng: &mut Rng, window_start: i32) -> Self {
        let first = rng.below(14) as i32;
        let days = 1 + rng.below((WINDOW_DAYS - first) as u32) as i32;
        let weekdays = 1 + rng.below(127);
        let dayparts = (0..1 + rng.below(2))
            .map(|_| {
                let from = QUARTER * rng.below(96) as i32;
                Interval { from, to: from + QUARTER * (4 + rng.below(48) as i32) }
            })
            .collect();
        let step = 3 + rng.below(8);
        let offset = rng.below(step) as usize;
        let first_day = window_start + first;
        Self { first_day, end_day: first_day + days, weekdays, dayparts, step: step as usize, offset }
    }

    /// When the campaign may run, in UTC, for each zone.
    fn plan_dayparts(&self, window_start: i32, summer: Interval) -> [Vec<Interval>; ZONES.len()] {
        let locals: Vec<Interval> = (self.first_day..self.end_day)
            .filter(|day| (self.weekdays >> ((day - window_start) % 7)) & 1 == 1)
            .flat_map(|day| self.dayparts.iter().map(move |daypart| daypart.on_day(day)))
            .collect();
        ZONES.each_ref().map(|zone| zone.to_utc_intervals(&locals, summer))
    }
}

/// Local times at which the screen is closed although its opening hours say otherwise.
fn draw_exceptions(rng: &mut Rng, window_start: i32) -> Vec<Interval> {
    (0..rng.below(4))
        .map(|_| {
            let day = window_start + rng.below(WINDOW_DAYS as u32) as i32;
            if rng.below(3) == 0 {
                let to = MINUTES_PER_DAY * (1 + rng.below(3) as i32);
                return Interval { from: 0, to }.on_day(day);
            }
            let from = QUARTER * rng.below(96) as i32;
            Interval { from, to: from + QUARTER * (1 + rng.below(32) as i32) }.on_day(day)
        })
        .collect()
}

fn main() {
    let mut setup = Rng::new(1);
    let screens: Vec<Screen> = (0..SCREENS).map(|_| Screen::draw(&mut setup)).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let year = 2026 + rng.below(20) as i32;
        let change = last_sunday(year, if rng.below(2) == 0 { MARCH } else { OCTOBER });
        let window_start = change - DAYS_BEFORE_CHANGE;
        let summer = summer_time(year);
        let campaigns: Vec<Campaign> = (0..CAMPAIGNS).map(|_| Campaign::draw(&mut rng, window_start)).collect();
        let dayparts: Vec<_> = campaigns.iter().map(|campaign| campaign.plan_dayparts(window_start, summer)).collect();

        let mut hash = Hash::default();
        let mut totals = vec![0; CAMPAIGNS];
        for (s, screen) in screens.iter().enumerate() {
            let available = screen.availability(&draw_exceptions(&mut rng, window_start), window_start, summer);
            for interval in &available {
                hash.add(interval.from as u32);
                hash.add(interval.to as u32);
            }
            for (c, campaign) in campaigns.iter().enumerate() {
                if s % campaign.step != campaign.offset {
                    continue;
                }
                let slots = intersect(&available, &dayparts[c][screen.zone]);
                let minutes: i32 = slots.iter().map(|slot| slot.to - slot.from).sum();
                hash.add(slots.len() as u32);
                hash.add(minutes as u32);
                totals[c] += minutes;
            }
        }
        for total in totals {
            hash.add(total as u32);
        }
        hash.value()
    });
}
