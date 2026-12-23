use std::collections::HashMap;

use lib::pool::{COUNTRIES, Screen, make_pool};
use lib::{Hash, Rng, run};

mod engine;
mod templates;

use engine::{Value, parse, render};
use templates::TEMPLATES;

const NOW: u32 = 1_798_000_000;
#[rustfmt::skip]
const BRANDS: [&str; 6] = ["Café \"Noir\"", "Ben & Søn's", "Fish <&> Chips", "Smørrebrød Hús", "Brød & Co", "L'Été"];
const WEATHER: [&str; 5] = ["sunny", "cloudy", "rain", "snow", "fog"];
const ALERTS: [&str; 5] = ["", "", "Wind > 90 km/h", "Black ice: don't drive", "Heat & smog"];
#[rustfmt::skip]
const PLACES: [&str; 9] = ["Århus", "Köln", "Málaga", "Bath & Wells", "King's Lynn", "Tromsø", "Oslo S", "Paris-Est", "Gent"];
#[rustfmt::skip]
const DISHES: [&str; 7] = ["Flat white", "Mac & cheese", "Crème brûlée", "Shepherd's pie", "Soup \"du jour\"", "Rösti", "Bao <spicy>"];
const LABELS: [&str; 4] = ["vegan", "gluten-free", "new!", "< 500 kcal"];
#[rustfmt::skip]
const PRODUCTS: [&str; 6] = ["Umbrella", "Earbuds \"Pro\"", "Rain coat", "Men's boots", "Sun cream 50+", "Thermos & cup"];
#[rustfmt::skip]
const TEAMS: [&str; 8] = ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"];

fn pick(rng: &mut Rng, from: &[&'static str]) -> &'static str {
    from[rng.below(from.len() as u32) as usize]
}

/// `min` to `min + extra` items.
fn list<T: Into<Value>>(rng: &mut Rng, min: u32, extra: u32, mut item: impl FnMut(&mut Rng) -> T) -> Value {
    let count = min + rng.below(extra + 1);
    Value::List((0..count).map(|_| item(rng).into()).collect())
}

fn object<const N: usize>(members: [(&'static str, Value); N]) -> Value {
    Value::Object(HashMap::from(members))
}

fn make_feed(rng: &mut Rng) -> Value {
    object([
        ("brand", pick(rng, &BRANDS).into()),
        ("now", (NOW + rng.below(86_400)).into()),
        (
            "weather",
            object([
                ("kind", pick(rng, &WEATHER).into()),
                ("high", temperature(rng, 35, 5)),
                ("alert", pick(rng, &ALERTS).into()),
                ("days", list(rng, 5, 5, make_day)),
            ]),
        ),
        ("departures", list(rng, 6, 6, make_departure)),
        ("menu", list(rng, 2, 1, make_course)),
        ("offers", list(rng, 4, 5, make_offer)),
        ("fixtures", list(rng, 6, 6, make_fixture)),
    ])
}

fn temperature(rng: &mut Rng, range: u32, below_zero: i64) -> Value {
    Value::Int(i64::from(rng.below(range)) - below_zero)
}

fn make_day(rng: &mut Rng) -> Value {
    object([
        ("at", (NOW + rng.below(10) * 86_400).into()),
        ("kind", pick(rng, &WEATHER).into()),
        ("high", temperature(rng, 35, 5)),
        ("low", temperature(rng, 20, 15)),
        ("rain", (rng.below(3) * rng.below(20)).into()),
    ])
}

fn make_departure(rng: &mut Rng) -> Value {
    object([
        ("at", (NOW + rng.below(7200)).into()),
        ("line", format!("{} {}", pick(rng, &["IC", "RE", "S"]), 1 + rng.below(99)).into()),
        ("to", pick(rng, &PLACES).into()),
        ("via", list(rng, 0, 3, |rng| pick(rng, &PLACES))),
        ("platform", (1 + rng.below(24)).into()),
        ("delay", if rng.below(3) == 0 { rng.below(40) } else { 0 }.into()),
    ])
}

fn make_course(rng: &mut Rng) -> Value {
    object([
        ("title", pick(rng, &["Déjeuner", "Drinks", "Sweet & small"]).into()),
        ("dishes", list(rng, 4, 4, make_dish)),
    ])
}

fn make_dish(rng: &mut Rng) -> Value {
    object([
        ("name", pick(rng, &DISHES).into()),
        ("price", (250 + rng.below(2500)).into()),
        ("hot", Value::Bool(rng.below(4) == 0)),
        ("labels", list(rng, 0, 2, |rng| pick(rng, &LABELS))),
    ])
}

fn make_offer(rng: &mut Rng) -> Value {
    object([
        ("sku", rng.below(1_000_000).into()),
        ("name", pick(rng, &PRODUCTS).into()),
        ("price", (99 + rng.below(150_000)).into()),
        ("was", (rng.below(2) * (150_000 + rng.below(100_000))).into()),
        ("left", if rng.below(3) == 0 { 1 + rng.below(9) } else { 0 }.into()),
        ("ends", (NOW + rng.below(1_000_000)).into()),
    ])
}

fn make_fixture(rng: &mut Rng) -> Value {
    object([
        ("home", pick(rng, &TEAMS).into()),
        ("away", pick(rng, &TEAMS).into()),
        ("at", (NOW + rng.below(86_400)).into()),
        ("live", Value::Bool(rng.below(3) == 0)),
        ("goals", rng.below(5).into()),
        ("against", rng.below(5).into()),
        ("minute", (1 + rng.below(90)).into()),
        ("stake", rng.below(2_000_000).into()),
    ])
}

fn screen_scope(s: &Screen) -> Value {
    object([(
        "screen",
        object([
            ("code", s.code.as_str().into()),
            ("name", s.name.as_str().into()),
            ("city", s.city.as_str().into()),
            ("venue", s.venue.as_str().into()),
            ("width", s.width.into()),
            ("height", s.height.into()),
            ("portrait", Value::Bool(s.height > s.width)),
            ("tags", Value::List(s.tags.iter().map(|tag| tag.as_str().into()).collect())),
        ]),
    )])
}

fn main() {
    let pool = make_pool(5000, 1);

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        let templates = TEMPLATES.map(|source| parse(source).expect("the templates are valid"));
        let feeds: HashMap<&str, Value> = COUNTRIES.into_iter().map(|country| (country, make_feed(&mut rng))).collect();
        for n in 0..4000 {
            let screen = &pool[rng.below(pool.len() as u32) as usize];
            let scopes = [&feeds[screen.country.as_str()], &screen_scope(screen)];
            let html = render(&templates[n % templates.len()], &scopes);
            if i % 8 == 7 {
                hash.add_bytes(html.as_bytes());
            } else {
                hash.add(html.len() as u32);
            }
        }
        hash.value()
    });
}
