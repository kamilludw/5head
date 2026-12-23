use std::borrow::{Borrow, Cow};
use std::collections::{HashMap, HashSet};
use std::mem;

use lib::pool::{Screen, TAGS, VENUES, make_pool};
use lib::{Hash, Rng, run};

const NIGHTS: u32 = 8;
const FIRST_NIGHT: u32 = 20_000;
const JOINING: u32 = 400;

#[derive(Clone, Copy, Debug)]
enum Field {
    Name,
    Country,
    City,
    Lat,
    Lon,
    Venue,
    Width,
    Height,
    FloorCents,
    WeeklyImpressions,
    OpenHour,
    CloseHour,
    BlockedCategories,
    Tags,
}

const FIELDS: [Field; 14] = [
    Field::Name,
    Field::Country,
    Field::City,
    Field::Lat,
    Field::Lon,
    Field::Venue,
    Field::Width,
    Field::Height,
    Field::FloorCents,
    Field::WeeklyImpressions,
    Field::OpenHour,
    Field::CloseHour,
    Field::BlockedCategories,
    Field::Tags,
];

#[derive(Clone, Copy, Debug, PartialEq)]
enum Value<'a> {
    Text(&'a str),
    Int(u32),
    Float(f64),
    Tags(&'a [String]),
}

struct Change<'a> {
    field: Field,
    from: Value<'a>,
    to: Value<'a>,
}

struct ScreenChange<'a> {
    code: &'a str,
    changes: Vec<Change<'a>>,
}

#[derive(Default)]
struct Patch<'a> {
    removed: Vec<&'a str>,
    added: Vec<&'a Screen>,
    changed: Vec<ScreenChange<'a>>,
}

impl Field {
    fn of(self, s: &Screen) -> Value<'_> {
        match self {
            Field::Name => Value::Text(&s.name),
            Field::Country => Value::Text(&s.country),
            Field::City => Value::Text(&s.city),
            Field::Lat => Value::Float(s.lat),
            Field::Lon => Value::Float(s.lon),
            Field::Venue => Value::Text(&s.venue),
            Field::Width => Value::Int(s.width),
            Field::Height => Value::Int(s.height),
            Field::FloorCents => Value::Int(s.floor_cents),
            Field::WeeklyImpressions => Value::Int(s.weekly_impressions),
            Field::OpenHour => Value::Int(s.open_hour),
            Field::CloseHour => Value::Int(s.close_hour),
            Field::BlockedCategories => Value::Int(s.blocked_categories),
            Field::Tags => Value::Tags(&s.tags),
        }
    }
}

impl Change<'_> {
    fn apply_to(&self, s: &mut Screen) {
        match (self.field, self.to) {
            (Field::Name, Value::Text(to)) => s.name = to.into(),
            (Field::Country, Value::Text(to)) => s.country = to.into(),
            (Field::City, Value::Text(to)) => s.city = to.into(),
            (Field::Lat, Value::Float(to)) => s.lat = to,
            (Field::Lon, Value::Float(to)) => s.lon = to,
            (Field::Venue, Value::Text(to)) => s.venue = to.into(),
            (Field::Width, Value::Int(to)) => s.width = to,
            (Field::Height, Value::Int(to)) => s.height = to,
            (Field::FloorCents, Value::Int(to)) => s.floor_cents = to,
            (Field::WeeklyImpressions, Value::Int(to)) => s.weekly_impressions = to,
            (Field::OpenHour, Value::Int(to)) => s.open_hour = to,
            (Field::CloseHour, Value::Int(to)) => s.close_hour = to,
            (Field::BlockedCategories, Value::Int(to)) => s.blocked_categories = to,
            (Field::Tags, Value::Tags(to)) => s.tags = to.to_vec(),
            (field, to) => unreachable!("{field:?} cannot be {to:?}"),
        }
    }
}

fn diff_screen<'a>(before: &'a Screen, after: &'a Screen) -> Vec<Change<'a>> {
    FIELDS
        .iter()
        .map(|&field| Change { field, from: field.of(before), to: field.of(after) })
        .filter(|change| change.from != change.to)
        .collect()
}

fn index_by_code<S: Borrow<Screen>>(screens: &[S]) -> HashMap<&str, &Screen> {
    screens.iter().map(|s| s.borrow()).map(|s| (s.code.as_str(), s)).collect()
}

fn diff<'a, S: Borrow<Screen>>(older: &'a [S], newer: &'a [Screen]) -> Patch<'a> {
    let before = index_by_code(older);
    let after = index_by_code(newer);
    let mut patch = Patch::default();
    for s in older {
        let code = s.borrow().code.as_str();
        if !after.contains_key(code) {
            patch.removed.push(code);
        }
    }
    for s in newer {
        let Some(old) = before.get(s.code.as_str()) else {
            patch.added.push(s);
            continue;
        };
        let changes = diff_screen(old, s);
        if !changes.is_empty() {
            patch.changed.push(ScreenChange { code: &s.code, changes });
        }
    }
    patch
}

fn apply<'a>(older: &'a [Screen], patch: &Patch<'a>) -> Vec<Cow<'a, Screen>> {
    let removed: HashSet<&str> = patch.removed.iter().copied().collect();
    let changed: HashMap<&str, &[Change]> = patch.changed.iter().map(|c| (c.code, c.changes.as_slice())).collect();
    let mut result = Vec::new();
    for s in older {
        let code = s.code.as_str();
        if removed.contains(code) {
            continue;
        }
        let mut screen = Cow::Borrowed(s);
        if let Some(changes) = changed.get(code) {
            for change in *changes {
                change.apply_to(screen.to_mut());
            }
        }
        result.push(screen);
    }
    result.extend(patch.added.iter().copied().map(Cow::Borrowed));
    result
}

fn prove(older: &[Screen], newer: &[Screen], patch: &Patch) {
    let result = apply(older, patch);
    let rest = diff(&result, newer);
    let is_empty = rest.removed.is_empty() && rest.added.is_empty() && rest.changed.is_empty();
    assert!(is_empty && result.len() == newer.len(), "the patch does not lead to the new snapshot");
}

// --- Snapshots

fn edit(s: &mut Screen, rng: &mut Rng) {
    match rng.below(9) {
        0 => s.floor_cents = 50 + rng.below(1950),
        1 => s.weekly_impressions = 500 + rng.below(400_000),
        2 => s.name += [" A", " B", " C", " D"][rng.below(4) as usize],
        3 => {
            s.lat += (rng.float() - 0.5) * 0.001;
            s.lon += (rng.float() - 0.5) * 0.001;
        }
        4 => s.venue = VENUES[rng.below(16) as usize].into(),
        5 => mem::swap(&mut s.width, &mut s.height),
        6 => {
            s.open_hour = rng.below(10);
            s.close_hour = 20 + rng.below(5);
        }
        7 if s.tags.len() > 2 => drop(s.tags.remove(0)),
        7 => s.tags.push(TAGS[rng.below(32) as usize].into()),
        _ => s.blocked_categories ^= 1 << rng.below(24),
    }
}

fn make_snapshot(night: u32) -> Vec<Screen> {
    let mut pool = make_pool(FIRST_NIGHT + JOINING * (NIGHTS - 1), 4).into_iter();
    let mut screens: Vec<Screen> = pool.by_ref().take(FIRST_NIGHT as usize).collect();
    for n in 1..=night {
        let mut rng = Rng::new(100 + n);
        screens.retain(|_| rng.below(50) != 0);
        for screen in &mut screens {
            if rng.below(20) != 0 {
                continue;
            }
            for _ in 0..1 + rng.below(3) {
                edit(screen, &mut rng);
            }
        }
        screens.extend(pool.by_ref().take(JOINING as usize));
    }
    let mut rng = Rng::new(200 + night);
    for i in (1..screens.len()).rev() {
        screens.swap(i, rng.below(i as u32 + 1) as usize);
    }
    screens
}

// --- Hashing

fn hash_value(hash: &mut Hash, value: Value) {
    match value {
        Value::Text(text) => hash.add_string(text),
        Value::Int(n) => hash.add_float(f64::from(n)),
        Value::Float(x) => hash.add_float(x),
        Value::Tags(tags) => {
            hash.add(tags.len() as u32);
            for tag in tags {
                hash.add_string(tag);
            }
        }
    }
}

fn hash_patch(patch: &Patch) -> u32 {
    let mut hash = Hash::default();
    hash.add(patch.removed.len() as u32);
    for code in &patch.removed {
        hash.add_string(code);
    }
    hash.add(patch.added.len() as u32);
    for s in &patch.added {
        hash.add_string(&s.code);
    }
    hash.add(patch.changed.len() as u32);
    for ScreenChange { code, changes } in &patch.changed {
        hash.add_string(code);
        for change in changes {
            hash.add(change.field as u32);
            hash_value(&mut hash, change.from);
            hash_value(&mut hash, change.to);
        }
    }
    hash.value()
}

fn main() {
    let snapshots: Vec<Vec<Screen>> = (0..NIGHTS).map(make_snapshot).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let night = rng.below(NIGHTS);
        let older = &snapshots[night as usize];
        let newer = &snapshots[((night + 1 + rng.below(NIGHTS - 1)) % NIGHTS) as usize];
        let patch = diff(older, newer);
        prove(older, newer, &patch);
        hash_patch(&patch)
    });
}
