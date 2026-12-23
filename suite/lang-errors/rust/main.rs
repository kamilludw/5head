use std::error::Error;
use std::fmt;

use lib::pool::{Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};

const LINES: u32 = 100_000;
const LINES_PER_ROUND: usize = 80_000;
const LOGGED: usize = 20;
const UNKNOWN_VENUES: [&str; 4] = ["kiosk", "library", "museum", "harbour"];

#[derive(Clone, Copy, Debug)]
enum Field {
    Code,
    Size,
    Hours,
    Floor,
    Position,
    Venue,
}
const FIELDS: usize = 6;

struct Size {
    width: i64,
    height: i64,
}

/// Minutes after midnight.
struct Hours {
    opens: i64,
    closes: i64,
}

/// In 1/10,000 degree.
struct Position {
    latitude: i64,
    longitude: i64,
}

struct Record {
    id: i64,
    size: Size,
    hours: Hours,
    floor_cents: i64,
    position: Position,
    venue: usize,
}

/// What is wrong with a value; which field it belongs to is known one level up.
#[derive(Debug)]
enum ValueError {
    Missing,
    Malformed(String),
    OutOfRange { value: i64, min: i64, max: i64 },
    Unknown(String),
}

#[derive(Debug)]
struct FieldError {
    field: Field,
    cause: ValueError,
}

impl fmt::Display for Field {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str(match self {
            Self::Code => "code",
            Self::Size => "size",
            Self::Hours => "hours",
            Self::Floor => "floor",
            Self::Position => "position",
            Self::Venue => "venue",
        })
    }
}

impl fmt::Display for ValueError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Self::Missing => f.write_str("missing"),
            Self::Malformed(text) => write!(f, "cannot read {text:?}"),
            Self::OutOfRange { value, min, max } => write!(f, "{value} is not between {min} and {max}"),
            Self::Unknown(text) => write!(f, "unknown name {text:?}"),
        }
    }
}

impl fmt::Display for FieldError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}: {}", self.field, self.cause)
    }
}

impl Error for ValueError {}

impl Error for FieldError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        Some(&self.cause)
    }
}

fn malformed(text: &str) -> ValueError {
    ValueError::Malformed(text.into())
}

fn required<'a>(text: Option<&&'a str>) -> Result<&'a str, ValueError> {
    text.copied().filter(|text| !text.is_empty()).ok_or(ValueError::Missing)
}

fn within(value: i64, min: i64, max: i64) -> Result<i64, ValueError> {
    if value < min || value > max {
        return Err(ValueError::OutOfRange { value, min, max });
    }
    Ok(value)
}

fn cut(text: &str, separator: char) -> Result<(&str, &str), ValueError> {
    text.split_once(separator).ok_or_else(|| malformed(text))
}

fn parse_digits(text: &str) -> Result<i64, ValueError> {
    if text.is_empty() || text.len() > 9 {
        return Err(malformed(text));
    }
    let mut value = 0;
    for byte in text.bytes() {
        if !byte.is_ascii_digit() {
            return Err(malformed(text));
        }
        value = value * 10 + i64::from(byte - b'0');
    }
    Ok(value)
}

/// The value in units of the last decimal: `one` is 10 to the power of `decimals`.
fn parse_decimal(text: &str, decimals: usize, one: i64) -> Result<i64, ValueError> {
    let unsigned = text.strip_prefix('-');
    let (whole, fraction) = cut(unsigned.unwrap_or(text), '.')?;
    if fraction.len() != decimals {
        return Err(malformed(text));
    }
    let value = parse_digits(whole)? * one + parse_digits(fraction)?;
    Ok(if unsigned.is_some() { -value } else { value })
}

fn parse_code(text: &str) -> Result<i64, ValueError> {
    let digits = text.strip_prefix("SCR-").ok_or_else(|| malformed(text))?;
    within(parse_digits(digits)?, 1, 999_999)
}

fn parse_dimension(text: &str) -> Result<i64, ValueError> {
    within(parse_digits(text)?, 1, 16_384)
}

fn parse_size(text: &str) -> Result<Size, ValueError> {
    let (width, height) = cut(text, 'x')?;
    Ok(Size { width: parse_dimension(width)?, height: parse_dimension(height)? })
}

fn parse_part(text: &str, max: i64) -> Result<i64, ValueError> {
    within(parse_digits(text)?, 0, max)
}

fn parse_time(text: &str) -> Result<i64, ValueError> {
    let (hour, minute) = cut(text, ':')?;
    Ok(parse_part(hour, 24)? * 60 + parse_part(minute, 59)?)
}

fn parse_hours(text: &str) -> Result<Hours, ValueError> {
    let (from, to) = cut(text, '-')?;
    let opens = parse_time(from)?;
    Ok(Hours { opens, closes: within(parse_time(to)?, opens + 1, 1440)? })
}

fn parse_money(text: &str) -> Result<i64, ValueError> {
    within(parse_decimal(text, 2, 100)?, 1, 100_000)
}

fn parse_degrees(text: &str, max: i64) -> Result<i64, ValueError> {
    within(parse_decimal(text, 4, 10_000)?, -max * 10_000, max * 10_000)
}

fn parse_position(text: &str) -> Result<Position, ValueError> {
    let (latitude, longitude) = cut(text, ',')?;
    Ok(Position { latitude: parse_degrees(latitude, 90)?, longitude: parse_degrees(longitude, 180)? })
}

fn parse_venue(text: &str) -> Result<usize, ValueError> {
    VENUES.iter().position(|venue| *venue == text).ok_or_else(|| ValueError::Unknown(text.into()))
}

fn parse_field<T>(
    field: Field,
    fields: &[&str],
    parse: impl Fn(&str) -> Result<T, ValueError>,
) -> Result<T, FieldError> {
    required(fields.get(field as usize)).and_then(parse).map_err(|cause| FieldError { field, cause })
}

fn parse_record(line: &str) -> Result<Record, FieldError> {
    let fields: Vec<&str> = line.split(';').collect();
    Ok(Record {
        id: parse_field(Field::Code, &fields, parse_code)?,
        size: parse_field(Field::Size, &fields, parse_size)?,
        hours: parse_field(Field::Hours, &fields, parse_hours)?,
        floor_cents: parse_field(Field::Floor, &fields, parse_money)?,
        position: parse_field(Field::Position, &fields, parse_position)?,
        venue: parse_field(Field::Venue, &fields, parse_venue)?,
    })
}

fn format_degrees(degrees: f64) -> String {
    let scaled = (degrees * 10_000.0 + 0.5).floor() as i64;
    let sign = if scaled < 0 { "-" } else { "" };
    format!("{sign}{}.{:04}", scaled.abs() / 10_000, scaled.abs() % 10_000)
}

fn write_line(s: &Screen, rng: &mut Rng) -> String {
    let opens = format!("{:02}:{:02}", s.open_hour, 15 * rng.below(4));
    let closes = format!("{:02}:00", s.close_hour);
    let longitude = format_degrees(s.lon);
    let mut fields = vec![
        s.code.clone(),
        format!("{}x{}", s.width, s.height),
        format!("{opens}-{closes}"),
        format!("{}.{:02}", s.floor_cents / 100, s.floor_cents % 100),
        format!("{},{longitude}", format_degrees(s.lat)),
        s.venue.clone(),
    ];
    if rng.below(10) >= 3 {
        return fields.join(";");
    }

    match rng.below(11) {
        0 => fields.truncate(1 + rng.below(5) as usize),
        1 => fields[rng.below(6) as usize].clear(),
        2..=4 => {
            let text = &mut fields[rng.below(6) as usize];
            let at = rng.below(text.len() as u32) as usize;
            text.replace_range(at..=at, "#");
        }
        5 => fields[Field::Size as usize] = format!("{}x{}", 20_000 + rng.below(10_000), s.height),
        6 => fields[Field::Hours as usize] = format!("{}:00-{closes}", 25 + rng.below(75)),
        7 => fields[Field::Hours as usize] = format!("{opens}-00:00"),
        8 => {
            let whole = 90 + rng.below(10);
            fields[Field::Position as usize] = format!("{whole}.{:04},{longitude}", 1 + rng.below(9999));
        }
        9 => fields[Field::Venue as usize] = UNKNOWN_VENUES[rng.below(4) as usize].into(),
        _ => fields[Field::Floor as usize] = "0.00".into(),
    }
    fields.join(";")
}

fn hash_record(hash: &mut Hash, record: &Record) {
    hash.add_int(record.id);
    hash.add_int(record.size.width);
    hash.add_int(record.size.height);
    hash.add_int(record.hours.opens);
    hash.add_int(record.hours.closes);
    hash.add_int(record.floor_cents);
    hash.add_int(record.position.latitude);
    hash.add_int(record.position.longitude);
    hash.add(record.venue as u32);
}

const KINDS: usize = 4;

/// Hashes what the error carries and returns the number of its kind.
fn hash_cause(hash: &mut Hash, cause: &ValueError) -> usize {
    match cause {
        ValueError::Missing => {
            hash.add(0);
            0
        }
        ValueError::Malformed(text) => {
            hash.add(1);
            hash.add_string(text);
            1
        }
        ValueError::OutOfRange { value, .. } => {
            hash.add(2);
            hash.add_int(*value);
            2
        }
        ValueError::Unknown(text) => {
            hash.add(3);
            hash.add_string(text);
            3
        }
    }
}

fn main() {
    let mut setup = Rng::new(10);
    let lines: Vec<String> = make_pool(LINES, 9).iter().map(|screen| write_line(screen, &mut setup)).collect();

    run(|i| {
        let start = Rng::new(i).below(LINES) as usize;
        let mut hash = Hash::default();
        let mut counts = [[0; FIELDS]; KINDS];
        let mut logged = 0;
        for n in 0..LINES_PER_ROUND {
            match parse_record(&lines[(start + n) % lines.len()]) {
                Ok(record) => hash_record(&mut hash, &record),
                Err(error) => {
                    let kind = hash_cause(&mut hash, &error.cause);
                    hash.add(error.field as u32);
                    counts[kind][error.field as usize] += 1;
                    if logged < LOGGED {
                        hash.add_string(&format!("line {n}: {error}"));
                        logged += 1;
                    }
                }
            }
        }
        for count in counts.iter().flatten() {
            hash.add(*count);
        }
        hash.value()
    });
}
