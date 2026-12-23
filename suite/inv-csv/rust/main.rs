use std::borrow::Cow;
use std::collections::hash_map::Entry;
use std::collections::{HashMap, HashSet};
use std::mem;
use std::sync::LazyLock;

use lib::pool::{COUNTRIES, Screen, TAGS, VENUES, make_pool};
use lib::{Hash, Rng, run};

#[derive(Clone, Copy)]
enum Column {
    Code,
    Name,
    Country,
    City,
    Lat,
    Lon,
    Venue,
    Size,
    Floor,
    Impressions,
    Hours,
    Tags,
}
const COLUMN_COUNT: usize = 12;

struct Frame {
    code: String,
    name: String,
    country: String,
    city: String,
    lat: f64,
    lon: f64,
    venue: String,
    width: u32,
    height: u32,
    floor_cents: u32,
    weekly_impressions: u32,
    open_hour: u32,
    close_hour: u32,
    tags: Vec<String>,
}

enum RowError {
    Columns { line: u32, found: usize },
    Malformed { line: u32 },
    Missing { line: u32, column: Column },
    Invalid { line: u32, column: Column, text: String },
    Duplicate { line: u32, code: String, first_line: u32 },
}

// --- Parsing

struct Row<'a> {
    line: u32,
    cells: Vec<Cow<'a, str>>,
    malformed: bool,
}

#[derive(Clone, Copy)]
enum State {
    Start,
    Bare,
    Quoted,
    Closed { at: usize },
}

fn is_space(char: u8) -> bool {
    matches!(char, b' ' | b'\t' | b'\r')
}

struct Reader<'a> {
    text: &'a str,
    pos: usize,
    line: u32,
}

impl<'a> Reader<'a> {
    fn new(text: &'a str) -> Self {
        Self { text, pos: 0, line: 1 }
    }

    fn read_row(&mut self) -> Row<'a> {
        let text = self.text;
        let mut row = Row { line: self.line, cells: Vec::with_capacity(COLUMN_COUNT), malformed: false };
        let mut state = State::Start;
        let mut unescaped = String::new();
        let mut from = self.pos;
        for (pos, &char) in text.as_bytes().iter().enumerate().skip(self.pos) {
            if char == b'\n' {
                self.line += 1;
            }

            match (state, char) {
                (State::Quoted, b'"') => state = State::Closed { at: pos },
                (State::Quoted, _) => {}
                (_, b',' | b'\n') => {
                    row.cells.push(end_cell(text, state, mem::take(&mut unescaped), from, pos));
                    if char == b'\n' {
                        self.pos = pos + 1;
                        return row;
                    }
                    state = State::Start;
                    from = pos + 1;
                }
                (State::Start, b'"') => {
                    state = State::Quoted;
                    from = pos + 1;
                }
                (State::Start, _) if !is_space(char) => state = State::Bare,
                (State::Closed { at }, b'"') if at == pos - 1 => {
                    unescaped.push_str(&text[from..pos]);
                    state = State::Quoted;
                    from = pos + 1;
                }
                (State::Closed { .. }, _) if !is_space(char) => row.malformed = true,
                _ => {}
            }
        }
        row.cells.push(end_cell(text, state, unescaped, from, text.len()));
        row.malformed |= matches!(state, State::Quoted);
        self.pos = text.len();
        row
    }
}

fn end_cell(text: &str, state: State, mut unescaped: String, from: usize, pos: usize) -> Cow<'_, str> {
    let last = match state {
        State::Closed { at } => &text[from..at],
        _ => &text[from..pos],
    };
    if unescaped.is_empty() {
        return Cow::Borrowed(last);
    }
    unescaped.push_str(last);
    Cow::Owned(unescaped)
}

/// Skips blank rows.
impl<'a> Iterator for Reader<'a> {
    type Item = Row<'a>;

    fn next(&mut self) -> Option<Row<'a>> {
        while self.pos < self.text.len() {
            let row = self.read_row();
            if row.cells.len() > 1 || !row.cells[0].trim().is_empty() {
                return Some(row);
            }
        }
        None
    }
}

// --- Validation. A parse function gets a trimmed, non-empty cell and returns `None` if it is invalid.

static COUNTRY_SET: LazyLock<HashSet<&str>> = LazyLock::new(|| HashSet::from(COUNTRIES));
static VENUE_SET: LazyLock<HashSet<&str>> = LazyLock::new(|| HashSet::from(VENUES));
static TAG_SET: LazyLock<HashSet<&str>> = LazyLock::new(|| HashSet::from(TAGS));

fn parse_code(cell: &str) -> Option<String> {
    let code = cell.to_ascii_uppercase();
    let digits = code.strip_prefix("SCR-")?;
    (digits.len() == 6 && digits.bytes().all(|b| b.is_ascii_digit())).then_some(code)
}

fn parse_text(cell: &str) -> Option<String> {
    Some(cell.split_whitespace().collect::<Vec<_>>().join(" "))
}

fn parse_country(cell: &str) -> Option<String> {
    let mut country = cell.to_ascii_uppercase();
    if country == "UK" {
        country = "GB".into();
    }
    COUNTRY_SET.contains(country.as_str()).then_some(country)
}

fn parse_venue(cell: &str) -> Option<String> {
    let venue = cell.to_ascii_lowercase().replace([' ', '-'], "_");
    VENUE_SET.contains(venue.as_str()).then_some(venue)
}

fn parse_decimal(cell: &str) -> Option<f64> {
    let text = cell.replacen(',', ".", 1);
    let unsigned = text.strip_prefix('-').unwrap_or(&text);
    let digits = unsigned.bytes().filter(u8::is_ascii_digit).count();
    let points = unsigned.bytes().filter(|&b| b == b'.').count();
    if digits == 0 || points > 1 || digits + points != unsigned.len() {
        return None;
    }
    text.parse().ok()
}

fn parse_degrees(cell: &str, limit: f64) -> Option<f64> {
    parse_decimal(cell).filter(|degrees| degrees.abs() <= limit)
}

fn parse_cents(cell: &str) -> Option<u32> {
    let amount = parse_decimal(cell)?;
    (amount > 0.0).then(|| (amount * 100.0 + 0.5).floor() as u32)
}

fn parse_count(cell: &str) -> Option<u32> {
    let mut count = 0u32;
    let mut digits = 0;
    for char in cell.bytes() {
        match char {
            b'0'..=b'9' if digits == 9 => return None,
            b'0'..=b'9' => {
                count = count * 10 + u32::from(char - b'0');
                digits += 1;
            }
            b' ' | b',' | b'\'' => {}
            _ => return None,
        }
    }
    (digits > 0).then_some(count)
}

fn parse_size(cell: &str) -> Option<(u32, u32)> {
    let lower = cell.to_ascii_lowercase();
    let (width, height) = lower.split_once('x')?;
    Some((parse_count(width)?, parse_count(height)?))
}

fn parse_hour(text: &str) -> Option<u32> {
    parse_count(text.strip_suffix(":00").unwrap_or(text))
}

fn parse_hours(cell: &str) -> Option<(u32, u32)> {
    if cell == "24h" {
        return Some((0, 24));
    }
    let (open, close) = cell.split_once('-')?;
    let (open, close) = (parse_hour(open)?, parse_hour(close)?);
    (open < close && close <= 24).then_some((open, close))
}

fn parse_tags(cell: &str) -> Option<Vec<String>> {
    let mut tags = Vec::new();
    for part in cell.split('|') {
        let tag = part.trim().to_ascii_lowercase();
        if tag.is_empty() || tags.contains(&tag) {
            continue;
        }
        if !TAG_SET.contains(tag.as_str()) {
            return None;
        }
        tags.push(tag);
    }
    tags.sort_unstable();
    Some(tags)
}

fn read<T>(row: &Row, column: Column, errors: &mut Vec<RowError>, parse: impl FnOnce(&str) -> Option<T>) -> Option<T> {
    let line = row.line;
    let text = row.cells[column as usize].trim();
    if text.is_empty() {
        errors.push(RowError::Missing { line, column });
        return None;
    }
    let value = parse(text);
    if value.is_none() {
        errors.push(RowError::Invalid { line, column, text: text.into() });
    }
    value
}

/// `None` if the row is faulty; then `errors` has the reasons.
fn normalise(row: &Row, errors: &mut Vec<RowError>) -> Option<Frame> {
    if row.malformed {
        errors.push(RowError::Malformed { line: row.line });
        return None;
    }
    if row.cells.len() != COLUMN_COUNT {
        errors.push(RowError::Columns { line: row.line, found: row.cells.len() });
        return None;
    }
    let code = read(row, Column::Code, errors, parse_code);
    let name = read(row, Column::Name, errors, parse_text);
    let country = read(row, Column::Country, errors, parse_country);
    let city = read(row, Column::City, errors, parse_text);
    let lat = read(row, Column::Lat, errors, |cell| parse_degrees(cell, 90.0));
    let lon = read(row, Column::Lon, errors, |cell| parse_degrees(cell, 180.0));
    let venue = read(row, Column::Venue, errors, parse_venue);
    let size = read(row, Column::Size, errors, parse_size);
    let floor_cents = read(row, Column::Floor, errors, parse_cents);
    let weekly_impressions = read(row, Column::Impressions, errors, parse_count);
    let hours = read(row, Column::Hours, errors, parse_hours);
    let tags = if row.cells[Column::Tags as usize].trim().is_empty() {
        Some(Vec::new())
    } else {
        read(row, Column::Tags, errors, parse_tags)
    };
    let (width, height) = size?;
    let (open_hour, close_hour) = hours?;
    Some(Frame {
        code: code?,
        name: name?,
        country: country?,
        city: city?,
        lat: lat?,
        lon: lon?,
        venue: venue?,
        width,
        height,
        floor_cents: floor_cents?,
        weekly_impressions: weekly_impressions?,
        open_hour,
        close_hour,
        tags: tags?,
    })
}

fn ingest(text: &str) -> (Vec<Frame>, Vec<RowError>) {
    let mut frames = Vec::new();
    let mut errors = Vec::new();
    let mut line_of: HashMap<String, u32> = HashMap::new();
    for row in Reader::new(text) {
        let Some(frame) = normalise(&row, &mut errors) else { continue };
        match line_of.entry(frame.code.clone()) {
            Entry::Occupied(first) => {
                errors.push(RowError::Duplicate { line: row.line, code: frame.code, first_line: *first.get() });
            }
            Entry::Vacant(slot) => {
                slot.insert(row.line);
                frames.push(frame);
            }
        }
    }
    (frames, errors)
}

// --- The feed

/// By column.
#[rustfmt::skip]
const INVALID: [&str; COLUMN_COUNT] = [
    "SCR-12A4", " ", "XX", " ", "91.5", "n/a",
    "billboard", "1080*1920", "-1.50", "12k", "22:00-06:00", "food|disco",
];

/// `units` as a decimal number with that many places.
fn decimal(units: i32, places: usize, point: &str) -> String {
    let sign = if units < 0 { "-" } else { "" };
    let digits = format!("{:0width$}", units.abs(), width = places + 1);
    let (whole, fraction) = digits.split_at(digits.len() - places);
    format!("{sign}{whole}{point}{fraction}")
}

fn thousands(n: u32, separator: &str) -> String {
    if n < 1000 { n.to_string() } else { format!("{}{separator}{:03}", n / 1000, n % 1000) }
}

fn messy_name(s: &Screen, style: u32) -> String {
    match style {
        0 | 1 => format!("{}, \"The {}\" side", s.name, s.city),
        2 => format!("{}   rear", s.name),
        3 => format!("{}\nLevel 2", s.name),
        _ => s.name.clone(),
    }
}

fn messy_venue(venue: &str, style: u32) -> String {
    match style {
        0 => venue.to_uppercase(),
        1 => venue.replace('_', " "),
        2 => venue.replace('_', "-"),
        _ => venue.into(),
    }
}

fn messy_hours(open: u32, close: u32, short: bool) -> String {
    match (short, open) {
        (false, _) => format!("{open:02}:00-{close}:00"),
        (true, 0) => "24h".into(),
        (true, _) => format!("{open}-{close}"),
    }
}

fn pick<'a>(rng: &mut Rng, from: &[&'a str]) -> &'a str {
    from[rng.below(from.len() as u32) as usize]
}

fn write_values(s: &Screen, rng: &mut Rng) -> [String; COLUMN_COUNT] {
    let lower = rng.below(10) == 0;
    let point = pick(rng, &[",", ".", "."]);
    let country = if s.country == "GB" { "UK" } else { &s.country };
    [
        if lower { s.code.to_lowercase() } else { s.code.clone() },
        messy_name(s, rng.below(20)),
        if lower { country.to_lowercase() } else { country.into() },
        s.city.clone(),
        decimal((s.lat * 1e6 + 0.5).floor() as i32, 6, point),
        decimal((s.lon * 1e6 + 0.5).floor() as i32, 6, point),
        messy_venue(&s.venue, rng.below(4)),
        format!("{}{}{}", s.width, pick(rng, &["x", " X "]), s.height),
        decimal(s.floor_cents as i32, 2, point),
        thousands(s.weekly_impressions, pick(rng, &["", ",", " ", "'"])),
        messy_hours(s.open_hour, s.close_hour, rng.below(2) == 0),
        s.tags.join(pick(rng, &["|", " | "])),
    ]
}

fn write_cell(value: &str, invalid: &str, rng: &mut Rng) -> String {
    let fault = rng.below(300);
    if fault == 0 {
        return String::new();
    }
    let mut cell = if fault == 1 { invalid.to_owned() } else { value.to_owned() };
    let style = rng.below(20);
    if style < 2 || cell.contains([',', '"', '\n']) {
        cell = format!("\"{}\"", cell.replace('"', "\"\""));
    }
    if style == 1 || style == 2 { format!("  {cell} ") } else { cell }
}

fn write_row(s: &Screen, rng: &mut Rng) -> String {
    let values = write_values(s, rng);
    let mut cells: Vec<String> =
        values.iter().zip(INVALID).map(|(value, invalid)| write_cell(value, invalid, rng)).collect();
    match rng.below(400) {
        0 => drop(cells.pop()),
        1 => cells.push("x".into()),
        2 => cells[Column::Name as usize] = "\"Old\" Town Hall".into(),
        _ => {}
    }
    cells.join(",") + pick(rng, &["\n", "\r\n", "\r\n"])
}

struct Feed {
    text: String,
    /// Where each frame's first row starts.
    starts: Vec<usize>,
}

fn make_feed() -> Feed {
    let mut rng = Rng::new(77);
    let pool = make_pool(20_000, 2);
    let mut text = String::new();
    let mut starts = Vec::with_capacity(pool.len());
    for (i, screen) in pool.iter().enumerate() {
        starts.push(text.len());
        text += &write_row(screen, &mut rng);
        if rng.below(25) == 0 {
            let earlier = rng.below(i as u32 + 1) as usize;
            text += &write_row(&pool[earlier], &mut rng);
        }
        if rng.below(50) == 0 {
            text += pick(&mut rng, &["\n", "  \r\n"]);
        }
    }
    text += "SCR-999999,\"Harbour Street 1";
    Feed { text, starts }
}

// --- Hashing

fn hash_error(hash: &mut Hash, error: &RowError) {
    match *error {
        RowError::Columns { line, found } => {
            hash.add(0);
            hash.add(line);
            hash.add(found as u32);
        }
        RowError::Malformed { line } => {
            hash.add(1);
            hash.add(line);
        }
        RowError::Missing { line, column } => {
            hash.add(2);
            hash.add(line);
            hash.add(column as u32);
        }
        RowError::Invalid { line, column, ref text } => {
            hash.add(3);
            hash.add(line);
            hash.add(column as u32);
            hash.add_string(text);
        }
        RowError::Duplicate { line, ref code, first_line } => {
            hash.add(4);
            hash.add(line);
            hash.add_string(code);
            hash.add(first_line);
        }
    }
}

fn hash_frame(hash: &mut Hash, f: &Frame, with_text: bool) {
    hash.add_float(f.lat);
    hash.add_float(f.lon);
    let tag_count = f.tags.len() as u32;
    for n in [f.width, f.height, f.floor_cents, f.weekly_impressions, f.open_hour, f.close_hour, tag_count] {
        hash.add(n);
    }
    if with_text {
        for text in [&f.code, &f.name, &f.country, &f.city, &f.venue].into_iter().chain(&f.tags) {
            hash.add_string(text);
        }
    }
}

fn main() {
    let feed = make_feed();

    run(|i| {
        let skipped = Rng::new(i).below(5000) as usize;
        let (frames, errors) = ingest(&feed.text[feed.starts[skipped]..]);
        let mut hash = Hash::default();
        hash.add(frames.len() as u32);
        for (n, frame) in frames.iter().enumerate() {
            hash_frame(&mut hash, frame, n % 8 == 0);
        }
        hash.add(errors.len() as u32);
        for error in &errors {
            hash_error(&mut hash, error);
        }
        hash.value()
    });
}
