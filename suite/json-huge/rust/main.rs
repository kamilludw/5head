use lib::pool::{Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};
use serde::Serialize;

mod catalogue;
mod report;

use catalogue::{Address, Catalogue, Contact, Daypart, Network, Panel, Photo, Rate, Site};
use report::{Query, make_report};

const SITES_PER_NETWORK: usize = 160;
#[rustfmt::skip]
const NETWORKS: [&str; 8] = [
    "Nordlicht Außenwerbung", "Café Média", "Gebrüder \"Groß\" & Söhne", "Österreich Plakat",
    "Señal Urbana", "Tromsø Skjerm", "Big Screen 🎬 Co", "Škoda & Čapek",
];
#[rustfmt::skip]
const LABELS: [&str; 8] = [
    "Foyer – north", "Główne wejście", "Lift \"B\"", "Quai n° 4",
    "Food court ☕", "Übergang Süd", "Rolltreppe ↑", "Kassen 1/2",
];
#[rustfmt::skip]
const NOTES: [&str; 6] = [
    "Ring \"Haus C\",\nthen ask for Zoë.", "Path: C:\\signage\\player", "Ladder needed\t(3 m)",
    "Clé à la réception", "Gate closes at 18:00", "Пропуск нужен",
];

fn pick(rng: &mut Rng, from: &[&'static str]) -> &'static str {
    from[rng.below(from.len() as u32) as usize]
}

fn make_catalogue(pool: &[Screen]) -> Catalogue {
    let mut rng = Rng::new(2);
    let networks = (1..)
        .zip(pool.chunks(SITES_PER_NETWORK))
        .map(|(id, screens)| Network {
            id,
            name: format!("{} {id}", pick(&mut rng, &NETWORKS)),
            contact: Contact {
                email: format!("sales{id}@example.com"),
                phone: (rng.below(3) != 0).then(|| format!("+00 {}", 100_000 + rng.below(900_000))),
            },
            sites: screens.iter().map(|screen| make_site(&mut rng, screen)).collect(),
        })
        .collect();
    Catalogue { owner: "Überblick \"Alles\" \\ Tout".into(), generated_at: 1_798_000_000, networks }
}

fn make_site(rng: &mut Rng, s: &Screen) -> Site {
    Site {
        r#ref: format!("SITE-{}", s.id),
        address: Address {
            street: s.name.clone(),
            zip: (rng.below(4) != 0).then(|| (10_000 + rng.below(90_000)).to_string()),
            city: s.city.clone(),
            country: s.country.clone(),
        },
        venue: s.venue.clone(),
        position: ((s.lat * 1_000_000.0).floor() as i32, (s.lon * 1_000_000.0).floor() as i32),
        notes: (rng.below(3) == 0).then(|| pick(rng, &NOTES).into()),
        panels: (1..=1 + rng.below(3)).map(|number| make_panel(rng, s, number)).collect(),
    }
}

fn make_panel(rng: &mut Rng, s: &Screen, number: u32) -> Panel {
    let code = format!("{}-{number}", s.code);
    Panel {
        label: (rng.below(3) != 0).then(|| pick(rng, &LABELS).into()),
        size: (s.width, s.height),
        audio: rng.below(5) == 0,
        installed: (rng.below(4) != 0)
            .then(|| format!("20{}-0{}-{}", 10 + rng.below(16), 1 + rng.below(9), 10 + rng.below(19))),
        hours: (0..7).map(|_| (rng.below(9), 18 + rng.below(7))).collect(),
        rates: random_dayparts(rng).into_iter().map(|daypart| make_rate(rng, s, daypart)).collect(),
        weekly: s.weekly_impressions + rng.below(50_000),
        blocked: (0..rng.below(5)).map(|_| rng.below(24)).collect(),
        tags: s.tags.clone(),
        photos: (rng.below(3) != 0)
            .then(|| (1..=1 + rng.below(3)).map(|number| make_photo(rng, &code, number)).collect()),
        code,
    }
}

fn random_dayparts(rng: &mut Rng) -> Vec<Daypart> {
    Daypart::ALL.into_iter().filter(|_| rng.below(4) != 0).collect()
}

fn make_rate(rng: &mut Rng, s: &Screen, daypart: Daypart) -> Rate {
    Rate { daypart, cpm: s.floor_cents + rng.below(1500), min_spend: (rng.below(2) != 0).then(|| rng.below(200_000)) }
}

fn make_photo(rng: &mut Rng, code: &str, number: u32) -> Photo {
    Photo {
        url: format!("https://img.example.com/{code}/{number}.jpg?v={}", rng.below(1000)),
        width: 400 * (1 + rng.below(4)),
        height: 300 * (1 + rng.below(4)),
    }
}

fn draw_query(rng: &mut Rng) -> Query {
    Query {
        min_weekly: rng.below(100_000),
        excluded_venue: pick(rng, &VENUES),
        budget: rng.below(100_000),
        markup_pct: rng.below(40),
    }
}

fn to_json(value: &impl Serialize) -> String {
    serde_json::to_string(value).expect("these types always serialise")
}

fn main() {
    let source = to_json(&make_catalogue(&make_pool(8000, 1)));

    run(|i| {
        let query = draw_query(&mut Rng::new(i));
        let catalogue: Catalogue = serde_json::from_str(&source).expect("the catalogue is valid");
        let mut hash = Hash::default();
        let text = to_json(&make_report(&catalogue, &query));
        if i % 8 == 7 {
            hash.add_bytes(text.as_bytes());
        } else {
            hash.add(text.len() as u32);
        }
        hash.value()
    });
}
