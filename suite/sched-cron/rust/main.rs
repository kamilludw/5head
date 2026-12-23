use lib::{Hash, Rng, run};

const EXPRESSIONS: usize = 6_000;
const INSTANTS: usize = 6;
const FIRES: usize = 5;
const LAST_INSTANT: u32 = 60_000_000;
const SEARCH_YEARS: u32 = 10;
const MINUTES_PER_DAY: u32 = 1440;
const DAMAGE: [&str; 8] = ["?", "x", "-", "/", ",", "*", "9", " "];

struct Field {
    min: u32,
    max: u32,
    names: &'static [&'static str],
}

const MONTHS: [&str; 12] = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
const WEEKDAYS: [&str; 7] = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"];
const FIELDS: [Field; 5] = [
    Field { min: 0, max: 59, names: &[] },
    Field { min: 0, max: 23, names: &[] },
    Field { min: 1, max: 31, names: &[] },
    Field { min: 1, max: 12, names: &MONTHS },
    Field { min: 0, max: 7, names: &WEEKDAYS },
];

struct Date {
    year: u32,
    month: u32,
    day: u32,
}

/// The day number of a date. Years start in March here, which puts the leap day last.
fn days_from_civil(Date { year, month, day }: Date) -> u32 {
    let year = if month > 2 { year } else { year - 1 };
    let months_since_march = (month + 9) % 12;
    let leap_days = year / 4 - year / 100 + year / 400;
    365 * year + leap_days + (153 * months_since_march + 2) / 5 + day - 1 - 719_468
}

/// The inverse of `days_from_civil`, for days from 1970 on.
fn civil_from_days(day_number: u32) -> Date {
    let shifted = day_number + 719_468;
    let era = shifted / 146_097;
    let day_of_era = shifted % 146_097;
    let year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let months_since_march = (5 * day_of_year + 2) / 153;
    let month = if months_since_march < 10 { months_since_march + 3 } else { months_since_march - 9 };
    Date {
        year: era * 400 + year_of_era + u32::from(month <= 2),
        month,
        day: day_of_year - (153 * months_since_march + 2) / 5 + 1,
    }
}

fn days_in_month(year: u32, month: u32) -> u32 {
    match month {
        2 if year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400)) => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

#[derive(Clone, Copy)]
enum ErrorKind {
    FieldCount,
    BadValue,
    OutOfRange,
    ReversedRange,
    BadStep,
}

struct CronError {
    kind: ErrorKind,
    field: usize,
}

/// The values of each field, ascending.
struct Schedule {
    minutes: Vec<u32>,
    hours: Vec<u32>,
    days: Vec<u32>,
    months: Vec<u32>,
    /// 0 is Sunday.
    weekdays: Vec<u32>,
    /// Whether a matching day of the month or a matching weekday is enough.
    either_day: bool,
}

fn parse_value(text: &str, index: usize) -> Result<u32, CronError> {
    let Field { min, max, names } = FIELDS[index];
    let value = match text.parse() {
        Ok(number) => number,
        Err(_) => {
            let name = names.iter().position(|name| name.eq_ignore_ascii_case(text));
            min + name.ok_or(CronError { kind: ErrorKind::BadValue, field: index })? as u32
        }
    };
    if value < min || value > max {
        return Err(CronError { kind: ErrorKind::OutOfRange, field: index });
    }
    Ok(value)
}

struct Item {
    from: u32,
    to: u32,
    step: u32,
}

fn parse_item(text: &str, index: usize) -> Result<Item, CronError> {
    let (range, step) = match text.split_once('/') {
        Some((range, step)) => (range, Some(step)),
        None => (text, None),
    };
    let Field { min: mut from, max: mut to, .. } = FIELDS[index];
    if range != "*" {
        if let Some((first, last)) = range.split_once('-') {
            from = parse_value(first, index)?;
            to = parse_value(last, index)?;
        } else {
            from = parse_value(range, index)?;
            if step.is_none() {
                to = from;
            }
        }
        if from > to {
            return Err(CronError { kind: ErrorKind::ReversedRange, field: index });
        }
    }
    let step = match step.map(str::parse) {
        None => 1,
        Some(Ok(step)) if step > 0 => step,
        Some(_) => return Err(CronError { kind: ErrorKind::BadStep, field: index }),
    };
    Ok(Item { from, to, step })
}

fn parse_field(text: &str, index: usize) -> Result<Vec<u32>, CronError> {
    let mut allowed = vec![false; FIELDS[index].max as usize + 1];
    for item in text.split(',') {
        let Item { from, to, step } = parse_item(item, index)?;
        for value in (from..=to).step_by(step as usize) {
            allowed[value as usize] = true;
        }
    }
    Ok((0..).zip(allowed).filter(|&(_, is_allowed)| is_allowed).map(|(value, _)| value).collect())
}

/// Sunday is both 0 and 7 in an expression, and 0 from here on.
fn fold_sunday(mut weekdays: Vec<u32>) -> Vec<u32> {
    if weekdays.last() == Some(&7) {
        weekdays.pop();
        if weekdays.first() != Some(&0) {
            weekdays.insert(0, 0);
        }
    }
    weekdays
}

impl Schedule {
    fn parse(expression: &str) -> Result<Self, CronError> {
        let texts: Vec<&str> = expression.split(' ').collect();
        let &[minutes, hours, days, months, weekdays] = texts.as_slice() else {
            return Err(CronError { kind: ErrorKind::FieldCount, field: 0 });
        };
        Ok(Self {
            minutes: parse_field(minutes, 0)?,
            hours: parse_field(hours, 1)?,
            days: parse_field(days, 2)?,
            months: parse_field(months, 3)?,
            weekdays: fold_sunday(parse_field(weekdays, 4)?),
            either_day: !days.starts_with('*') && !weekdays.starts_with('*'),
        })
    }

    /// The first matching minute of the day that is not before `from`.
    fn next_time(&self, from: u32) -> Option<u32> {
        let hour = from / 60;
        if self.hours.contains(&hour)
            && let Some(minute) = self.minutes.iter().find(|&&minute| minute >= from % 60)
        {
            return Some(hour * 60 + minute);
        }
        self.hours.iter().find(|&&later| later > hour).map(|later| later * 60 + self.minutes[0])
    }

    /// The first matching day that is not before `from`.
    fn next_day(&self, from: u32) -> Option<u32> {
        let Date { mut year, mut month, mut day } = civil_from_days(from);
        let last_year = year + SEARCH_YEARS;
        while year <= last_year {
            if self.months.contains(&month) {
                let before_month = days_from_civil(Date { year, month, day: 1 }) - 1;
                for day in day..=days_in_month(year, month) {
                    let in_days = self.days.contains(&day);
                    // 1970-01-01 was a Thursday.
                    let in_weekdays = self.weekdays.contains(&((before_month + day + 4) % 7));
                    if in_days && in_weekdays || self.either_day && (in_days || in_weekdays) {
                        return Some(before_month + day);
                    }
                }
            }
            day = 1;
            month += 1;
            if month > 12 {
                month = 1;
                year += 1;
            }
        }
        None
    }

    fn next_fire(&self, after: u32) -> Option<u32> {
        let start = after + 1;
        let today = start / MINUTES_PER_DAY;
        let time = self.next_time(start % MINUTES_PER_DAY);
        let day = self.next_day(if time.is_some() { today } else { today + 1 })?;
        let minute_of_day = match time {
            Some(time) if day == today => time,
            _ => self.hours[0] * 60 + self.minutes[0],
        };
        Some(day * MINUTES_PER_DAY + minute_of_day)
    }
}

fn draw_field(rng: &mut Rng, &Field { min, max, names }: &Field) -> String {
    let kind = rng.below(8);
    let named = rng.below(2) == 0;
    let draw_value = |rng: &mut Rng| min + rng.below(max - min + 1);
    let write = |value: u32| match names.get((value - min) as usize) {
        Some(name) if named => name.to_string(),
        _ => value.to_string(),
    };
    match kind {
        0..3 => "*".to_string(),
        3 => format!("*/{}", 2 + rng.below(14)),
        4 => {
            let value = draw_value(rng);
            format!("{}/{}", write(value), 2 + rng.below(6))
        }
        _ => {
            let items: Vec<String> = (0..1 + rng.below(3))
                .map(|_| {
                    let shape = rng.below(4);
                    let a = draw_value(rng);
                    if shape < 2 {
                        return write(a);
                    }
                    let b = draw_value(rng);
                    let range = format!("{}-{}", write(a.min(b)), write(a.max(b)));
                    if shape == 2 { range } else { format!("{range}/{}", 2 + rng.below(6)) }
                })
                .collect();
            items.join(",")
        }
    }
}

fn draw_expression(rng: &mut Rng) -> String {
    let fields: Vec<String> = FIELDS.iter().map(|field| draw_field(rng, field)).collect();
    let mut text = fields.join(" ");
    if rng.below(4) == 0 {
        text = text.to_lowercase();
    }
    if rng.below(12) == 0 {
        let at = rng.below(text.len() as u32) as usize;
        text.replace_range(at..=at, DAMAGE[rng.below(DAMAGE.len() as u32) as usize]);
    }
    text
}

fn hash_fires(hash: &mut Hash, rng: &mut Rng, schedule: &Schedule) {
    for _ in 0..INSTANTS {
        let mut minute = rng.below(LAST_INSTANT);
        for _ in 0..FIRES {
            let next = schedule.next_fire(minute);
            hash.add(next.unwrap_or(0));
            let Some(next) = next else { break };
            minute = next;
        }
    }
}

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..EXPRESSIONS {
            let expression = draw_expression(&mut rng);
            match Schedule::parse(&expression) {
                Ok(schedule) => hash_fires(&mut hash, &mut rng, &schedule),
                Err(CronError { kind, field }) => {
                    hash.add(kind as u32);
                    hash.add(field as u32);
                }
            }
        }
        hash.value()
    });
}
