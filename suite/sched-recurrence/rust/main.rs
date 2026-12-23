use std::collections::HashSet;

use lib::{Hash, Rng, run};

const MINUTES_PER_DAY: i32 = 1440;
const SUNDAY: i32 = 6;
const MARCH: i32 = 3;
const OCTOBER: i32 = 10;

/// Months are counted from January of year 0, so that intervals can be added to them.
fn month_index(year: i32, month: i32) -> i32 {
    year * 12 + month - 1
}

/// The day number of the first of the month. Years start in March here, which puts the leap day last.
fn first_of_month(index: i32) -> i32 {
    let shifted = index - 2;
    let year = shifted / 12;
    let months_since_march = shifted % 12;
    let days_before_month = (153 * months_since_march + 2) / 5;
    365 * year + year / 4 - year / 100 + year / 400 + days_before_month - 719_468
}

/// The month that a day is in; the inverse of `first_of_month`.
fn month_of(day: i32) -> i32 {
    let shifted = day + 719_468;
    let era = shifted / 146_097;
    let day_of_era = shifted % 146_097;
    let year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let months_since_march = (5 * day_of_year + 2) / 153;
    (era * 400 + year_of_era) * 12 + months_since_march + 2
}

/// 0 is Monday.
fn weekday_of(day: i32) -> i32 {
    (day + 3) % 7
}

fn last_weekday_of_month(month: i32, weekday: i32) -> i32 {
    let last = first_of_month(month + 1) - 1;
    last - (weekday_of(last) - weekday + 7) % 7
}

struct Zone {
    offset: i32,
    has_summer_time: bool,
}

fn is_summer_time(minute: i32) -> bool {
    let year = month_of(minute / MINUTES_PER_DAY) / 12;
    let from = last_weekday_of_month(month_index(year, MARCH), SUNDAY) * MINUTES_PER_DAY + 60;
    let to = last_weekday_of_month(month_index(year, OCTOBER), SUNDAY) * MINUTES_PER_DAY + 60;
    (from..to).contains(&minute)
}

impl Zone {
    fn draw(rng: &mut Rng) -> Self {
        Self { offset: 30 * (rng.below(49) as i32 - 22), has_summer_time: rng.below(3) != 0 }
    }

    fn to_utc(&self, local_minute: i32) -> i32 {
        let standard = local_minute - self.offset;
        if self.has_summer_time && is_summer_time(standard - 60) { standard - 60 } else { standard }
    }
}

enum Nth {
    First(i32),
    Last,
}

enum Monthly {
    Day(i32),
    Weekday { weekday: i32, nth: Nth },
}

enum Pattern {
    Daily {
        interval: i32,
    },
    Weekly {
        interval: i32,
        /// Bit 0 is Monday.
        weekdays: u32,
    },
    Monthly {
        interval: i32,
        day: Monthly,
    },
}

impl Monthly {
    fn day_in(&self, month: i32) -> Option<i32> {
        let first = first_of_month(month);
        match *self {
            Self::Day(day) => Some(first + day - 1).filter(|&day| day < first_of_month(month + 1)),
            Self::Weekday { weekday, nth: Nth::Last } => Some(last_weekday_of_month(month, weekday)),
            Self::Weekday { weekday, nth: Nth::First(nth) } => {
                Some(first + (weekday - weekday_of(first) + 7) % 7 + 7 * (nth - 1))
            }
        }
    }
}

impl Pattern {
    fn draw(rng: &mut Rng) -> Self {
        match rng.below(4) {
            0 => Self::Daily { interval: 1 + rng.below(3) as i32 },
            1 => Self::Weekly { interval: 1 + rng.below(3) as i32, weekdays: 1 + rng.below(127) },
            2 => Self::Monthly { interval: 1 + rng.below(2) as i32, day: Monthly::Day(1 + rng.below(31) as i32) },
            _ => {
                let interval = 1 + rng.below(2) as i32;
                let weekday = rng.below(7) as i32;
                let nth = match rng.below(5) {
                    0 => Nth::Last,
                    n => Nth::First(n as i32),
                };
                Self::Monthly { interval, day: Monthly::Weekday { weekday, nth } }
            }
        }
    }

    /// The days from `first` to `last` on which the pattern falls, in order.
    fn matching_days(&self, first: i32, last: i32) -> Vec<i32> {
        match self {
            Self::Daily { interval } => (first..=last).step_by(*interval as usize).collect(),
            Self::Weekly { interval, weekdays } => (first - weekday_of(first)..=last)
                .step_by(7 * *interval as usize)
                .flat_map(|monday| (0..7).filter(|weekday| (weekdays >> weekday) & 1 == 1).map(move |w| monday + w))
                .filter(|day| (first..=last).contains(day))
                .collect(),
            Self::Monthly { interval, day } => (month_of(first)..)
                .step_by(*interval as usize)
                .take_while(|&month| first_of_month(month) <= last)
                .filter_map(|month| day.day_in(month))
                .filter(|day| (first..=last).contains(day))
                .collect(),
        }
    }
}

enum End {
    Until(i32),
    Count(usize),
}

struct Rule {
    pattern: Pattern,
    first_day: i32,
    end: End,
    excluded: HashSet<i32>,
    /// Local minutes from midnight; `to` is above 1440 if the daypart ends the next day.
    from: i32,
    to: i32,
}

impl Rule {
    fn draw(rng: &mut Rng, new_year: i32) -> Self {
        let pattern = Pattern::draw(rng);
        let first_day = new_year + rng.below(120) as i32;
        let end = if rng.below(2) == 0 {
            End::Until(first_day + rng.below(365) as i32)
        } else {
            End::Count(1 + rng.below(200) as usize)
        };
        let excluded = (0..rng.below(12)).map(|_| first_day + rng.below(200) as i32).collect();
        let from = 15 * rng.below(96) as i32;
        Self { pattern, first_day, end, excluded, from, to: from + 15 * (1 + rng.below(40) as i32) }
    }

    fn occurrences(&self, last_day: i32) -> Vec<i32> {
        let mut days = match self.end {
            End::Until(day) => self.pattern.matching_days(self.first_day, day.min(last_day)),
            End::Count(count) => {
                let mut days = self.pattern.matching_days(self.first_day, last_day);
                days.truncate(count);
                days
            }
        };
        days.retain(|day| !self.excluded.contains(day));
        days
    }
}

#[derive(Clone)]
struct Node {
    due: u32,
    bucket: Option<usize>,
    previous: Option<u32>,
    next: Option<u32>,
}

const LEVEL_BITS: usize = 6;
const LEVEL_SIZE: usize = 1 << LEVEL_BITS;
const LEVELS: usize = 4;

/// Holds timers by id, from 0. Minutes are counted from the wheel's start.
struct TimerWheel {
    now: u32,
    nodes: Vec<Node>,
    /// First timer of each bucket, level by level.
    heads: [Option<u32>; LEVELS * LEVEL_SIZE],
}

impl TimerWheel {
    fn new(count: usize) -> Self {
        Self {
            now: 0,
            nodes: vec![Node { due: 0, bucket: None, previous: None, next: None }; count],
            heads: [None; LEVELS * LEVEL_SIZE],
        }
    }

    /// The timer must not be scheduled yet. One that is overdue fires in the next minute.
    fn schedule(&mut self, id: u32, due: u32) {
        self.nodes[id as usize].due = due.max(self.now + 1);
        self.link(id);
    }

    /// The timer must be scheduled.
    fn unschedule(&mut self, id: u32) {
        let node = &mut self.nodes[id as usize];
        let bucket = node.bucket.take().expect("the timer is scheduled");
        let (previous, next) = (node.previous, node.next);
        match previous {
            None => self.heads[bucket] = next,
            Some(previous) => self.nodes[previous as usize].next = next,
        }
        if let Some(next) = next {
            self.nodes[next as usize].previous = previous;
        }
    }

    /// Moves on by a minute and returns the timers that are due, in order. Call `take` before firing each.
    fn tick(&mut self) -> Vec<u32> {
        self.now += 1;
        for level in 1..LEVELS {
            if !self.now.is_multiple_of(1 << (level * LEVEL_BITS)) {
                break;
            }
            self.cascade(level);
        }
        let mut due = self.ids_in(self.now as usize % LEVEL_SIZE);
        due.sort_unstable();
        due
    }

    /// Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it.
    fn take(&mut self, id: u32) -> bool {
        let is_due = self.nodes[id as usize].bucket == Some(self.now as usize % LEVEL_SIZE);
        if is_due {
            self.unschedule(id);
        }
        is_due
    }

    /// Spreads the current bucket of a level over the levels below.
    fn cascade(&mut self, level: usize) {
        let bucket = level * LEVEL_SIZE + (self.now as usize >> (level * LEVEL_BITS)) % LEVEL_SIZE;
        let ids = self.ids_in(bucket);
        self.heads[bucket] = None;
        for id in ids {
            self.link(id);
        }
    }

    fn ids_in(&self, bucket: usize) -> Vec<u32> {
        std::iter::successors(self.heads[bucket], |&id| self.nodes[id as usize].next).collect()
    }

    fn link(&mut self, id: u32) {
        let node = &mut self.nodes[id as usize];
        let wait = node.due - self.now;
        let mut level = 0;
        while wait >= 1 << ((level + 1) * LEVEL_BITS) {
            level += 1;
        }
        let bucket = level * LEVEL_SIZE + (node.due as usize >> (level * LEVEL_BITS)) % LEVEL_SIZE;
        let next = self.heads[bucket].replace(id);
        node.bucket = Some(bucket);
        node.previous = None;
        node.next = next;
        if let Some(next) = next {
            self.nodes[next as usize].previous = Some(id);
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Waiting,
    Live,
    Ended,
    Cancelled,
}

struct Play {
    rule: usize,
    state: State,
    start: u32,
    end: u32,
}

const RULES: usize = 300;
const ZONES_PER_RULE: usize = 8;
const DAYS_BEFORE: i32 = 2;
const WHEEL_DAYS: i32 = 370;

/// Every occurrence of `RULES` random rules, in minutes from `DAYS_BEFORE` days before the year.
fn plan_plays(rng: &mut Rng, year: i32) -> Vec<Play> {
    let new_year = first_of_month(month_index(year, 1));
    let last_day = first_of_month(month_index(year + 1, 1)) - 1;
    let epoch = (new_year - DAYS_BEFORE) * MINUTES_PER_DAY;
    let mut plays = Vec::new();
    for id in 0..RULES {
        let rule = Rule::draw(rng, new_year);
        let days = rule.occurrences(last_day);
        for _ in 0..ZONES_PER_RULE {
            let zone = Zone::draw(rng);
            for day in &days {
                let midnight = day * MINUTES_PER_DAY;
                let start = (zone.to_utc(midnight + rule.from) - epoch) as u32;
                let end = (zone.to_utc(midnight + rule.to) - epoch) as u32;
                plays.push(Play { rule: id, state: State::Waiting, start, end });
            }
        }
    }
    plays
}

/// Starts and ends plays as the wheel's timers fire; a play's timer has the play's index as id.
struct Playout {
    plays: Vec<Play>,
    wheel: TimerWheel,
    live: [u32; RULES],
    cancelled: u32,
    postponed: u32,
}

impl Playout {
    fn new(plays: Vec<Play>) -> Self {
        let mut wheel = TimerWheel::new(plays.len());
        for (id, play) in plays.iter().enumerate() {
            wheel.schedule(id as u32, play.start);
        }
        Self { plays, wheel, live: [0; RULES], cancelled: 0, postponed: 0 }
    }

    /// Starts or ends the play; true if it started.
    fn fire(&mut self, id: u32) -> bool {
        let play = &mut self.plays[id as usize];
        if play.state == State::Live {
            play.state = State::Ended;
            self.live[play.rule] -= 1;
            return false;
        }
        play.state = State::Live;
        self.live[play.rule] += 1;
        self.wheel.schedule(id, play.end);
        true
    }

    fn cancel(&mut self, id: u32) {
        let play = &mut self.plays[id as usize];
        match play.state {
            State::Ended | State::Cancelled => return,
            State::Live => self.live[play.rule] -= 1,
            State::Waiting => {}
        }
        play.state = State::Cancelled;
        self.wheel.unschedule(id);
        self.cancelled += 1;
    }

    fn postpone(&mut self, id: u32, minutes: u32) {
        let play = &mut self.plays[id as usize];
        if play.state != State::Waiting {
            return;
        }
        play.start += minutes;
        play.end += minutes;
        self.wheel.unschedule(id);
        self.wheel.schedule(id, play.start);
        self.postponed += 1;
    }
}

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        let year = 2026 + rng.below(4) as i32;
        let mut playout = Playout::new(plan_plays(&mut rng, year));
        let count = playout.plays.len() as u32;
        for _ in 0..WHEEL_DAYS * MINUTES_PER_DAY {
            for id in playout.wheel.tick() {
                if !playout.wheel.take(id) {
                    continue;
                }
                let started = playout.fire(id);
                hash.add(playout.wheel.now);
                hash.add(id);
                hash.add(playout.live[playout.plays[id as usize].rule]);
                if !started {
                    continue;
                }
                match rng.below(16) {
                    0 => playout.cancel(rng.below(count)),
                    1 => playout.postpone(rng.below(count), 1 + rng.below(4320)),
                    _ => {}
                }
            }
        }
        for n in [count, playout.cancelled, playout.postponed] {
            hash.add(n);
        }
        hash.value()
    });
}
