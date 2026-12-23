use lib::pool::{COUNTRIES, Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};
use serde::Serialize;
use serde_json::{Value, json};

mod request;
mod translate;

use translate::translate;

const NOW: i64 = 1_798_000_000_000;
const COUNT: u32 = 4096;
const COUNTRY_CODES: [&str; 12] = ["AUT", "BEL", "DNK", "EST", "ESP", "FIN", "FRA", "GBR", "IRL", "NLD", "NOR", "SWE"];
/// In the order of the pool's venues.
const VENUE_TYPES: [&str; 16] = [
    "transit.airports",
    "transit.buses.shelter",
    "leisure.cafes",
    "leisure.cinemas",
    "health.gyms",
    "retail.malls",
    "transit.subway",
    "office.lobbies",
    "retail.gas_stations",
    "leisure.bars",
    "transit.train_stations",
    "retail.convenience",
    "leisure.stadiums",
    "outdoor.urban_panels",
    "retail.grocery",
    "education.colleges",
];
#[rustfmt::skip]
const CATEGORIES: [&str; 11] = [
    "IAB7-39", "IAB7-42", "IAB8-5", "IAB8-18", "IAB9-7", "IAB11-4", "IAB14-1", "IAB23", "IAB25-3", "IAB26", "IAB24",
];
const CURRENCIES: [&str; 5] = ["EUR", "GBP", "DKK", "NOK", "SEK"];
const PUBLISHERS: [&str; 4] = ["Café Média", "Nordlicht \"Außen\"", "Señal & Co", "Big Screen 🎬"];
const USER_AGENT: &str =
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2";

/// The ten ways in which one request in ten is broken.
#[derive(Clone, Copy, PartialEq)]
enum Defect {
    Cut,
    Type,
    Id,
    Dooh,
    Tmax,
    At,
    Cur,
    Venue,
    Imp,
    Media,
}

#[rustfmt::skip]
const DEFECTS: [Defect; 10] = [
    Defect::Cut, Defect::Type, Defect::Id, Defect::Dooh, Defect::Tmax,
    Defect::At, Defect::Cur, Defect::Venue, Defect::Imp, Defect::Media,
];

fn pick<T: Copy>(rng: &mut Rng, from: &[T]) -> T {
    from[rng.below(from.len() as u32) as usize]
}

/// `None` every second time on average.
fn maybe<T>(rng: &mut Rng, value: impl FnOnce(&mut Rng) -> T) -> Option<T> {
    (rng.below(2) == 0).then(|| value(rng))
}

/// Removes the members that are null.
fn compact(mut value: Value) -> Value {
    if let Value::Object(members) = &mut value {
        members.retain(|_, member| !member.is_null());
    }
    value
}

fn make_request(rng: &mut Rng, s: &Screen) -> String {
    let defect = (rng.below(10) == 0).then(|| pick(rng, &DEFECTS));
    let has = |wanted| defect == Some(wanted);
    let request = compact(json!({
        "at": if has(Defect::At) { Some(7) } else { maybe(rng, |rng| 1 + rng.below(3)) },
        "badv": maybe(rng, |rng| make_strings(rng, 6, |rng| format!("brand{}.example", rng.below(500)))),
        "bcat": maybe(rng, |rng| make_strings(rng, 8, |rng| pick(rng, &CATEGORIES).into())),
        "cur": if has(Defect::Cur) { Some(vec!["XBT"]) } else { maybe(rng, |rng| vec![pick(rng, &CURRENCIES), "USD"]) },
        "device": (rng.below(8) != 0).then(|| make_device(rng, s)),
        "dooh": (!has(Defect::Dooh)).then(|| make_dooh(rng, s, has(Defect::Venue))),
        "id": (!has(Defect::Id)).then(|| make_id(rng)),
        "imp": if has(Defect::Imp) { Vec::new() } else { make_imps(rng, s, has(Defect::Media)) },
        "regs": { "coppa": 0, "ext": { "gdpr": rng.below(2) }, "gpp_sid": [2, 6] },
        "source": maybe(rng, make_source),
        "test": maybe(rng, |rng| rng.below(2)),
        "tmax": match defect {
            Some(Defect::Tmax) => json!(40),
            Some(Defect::Type) => json!("120"),
            _ => json!(maybe(rng, |rng| 100 + rng.below(400))),
        },
    }));
    let mut text = to_json(&request);
    if has(Defect::Cut) {
        text.pop();
    }
    text
}

/// Fewer than `limit` strings.
fn make_strings(rng: &mut Rng, limit: u32, mut item: impl FnMut(&mut Rng) -> String) -> Vec<String> {
    (0..rng.below(limit)).map(|_| item(rng)).collect()
}

fn make_id(rng: &mut Rng) -> String {
    [(); 4].map(|()| (10_000_000 + rng.below(90_000_000)).to_string()).join("-")
}

fn make_device(rng: &mut Rng, s: &Screen) -> Value {
    compact(json!({
        "devicetype": 8,
        "geo": maybe(rng, |_| json!({
            "city": s.city,
            "country": COUNTRIES.iter().position(|country| *country == s.country).map(|i| COUNTRY_CODES[i]),
            "lat": (s.lat * 1_000_000.0).floor() as i64,
            "lon": (s.lon * 1_000_000.0).floor() as i64,
            "type": 1,
        })),
        "h": s.height,
        "ifa": make_id(rng),
        "ip": format!("10.{}.{}.{}", rng.below(256), rng.below(256), rng.below(256)),
        "os": "Linux",
        "ua": USER_AGENT,
        "w": s.width,
    }))
}

fn make_dooh(rng: &mut Rng, s: &Screen, unknown_venue: bool) -> Value {
    let venue = VENUES.iter().position(|venue| *venue == s.venue).map(|i| VENUE_TYPES[i]);
    json!({
        "domain": "screens.example.com",
        "id": s.code,
        "name": s.name,
        "publisher": { "id": format!("pub-{}", rng.below(200)), "name": pick(rng, &PUBLISHERS) },
        "venuetype": if unknown_venue { json!(["space.station"]) } else { json!(["partner.custom", venue]) },
        "venuetypetax": 1,
    })
}

fn make_source(rng: &mut Rng) -> Value {
    json!({
        "fd": 1,
        "schain": {
            "complete": 1,
            "nodes": (0..1 + rng.below(3))
                .map(|n| json!({ "asi": format!("ssp{n}.example"), "hp": 1, "sid": rng.below(100_000).to_string() }))
                .collect::<Vec<_>>(),
            "ver": "1.0",
        },
        "tid": make_id(rng),
    })
}

fn make_imps(rng: &mut Rng, s: &Screen, without_media: bool) -> Vec<Value> {
    (1..=1 + rng.below(4)).map(|number| make_imp(rng, s, number, without_media)).collect()
}

fn make_imp(rng: &mut Rng, s: &Screen, number: u32, without_media: bool) -> Value {
    let is_banner = !without_media && rng.below(3) == 0;
    let is_video = !without_media && !is_banner;
    compact(json!({
        "banner": is_banner.then(|| json!({ "h": s.height, "mimes": ["image/jpeg", "image/png"], "w": s.width })),
        "bidfloor": maybe(rng, |rng| i64::from(rng.below(20_000_000)) - 500_000),
        "bidfloorcur": maybe(rng, |rng| pick(rng, &CURRENCIES)),
        "dt": maybe(rng, |rng| NOW / 1000 + i64::from(rng.below(600))),
        "id": number.to_string(),
        "instl": 1,
        "pmp": maybe(rng, |rng| json!({
            "deals": (0..1 + rng.below(3)).map(|_| make_deal(rng)).collect::<Vec<_>>(),
            "private_auction": rng.below(2),
        })),
        "qty": maybe(rng, |rng| json!({ "multiplier": 100 + rng.below(20_000), "sourcetype": 1 })),
        "secure": 1,
        "video": is_video.then(|| compact(json!({
            "h": s.height,
            "maxduration": maybe(rng, |rng| 10 + rng.below(20)),
            "mimes": ["video/mp4", "video/webm"],
            "minduration": maybe(rng, |rng| 3 + rng.below(9)),
            "protocols": [2, 3, 5, 6],
            "w": s.width,
        }))),
    }))
}

fn make_deal(rng: &mut Rng) -> Value {
    compact(json!({
        "at": maybe(rng, |rng| 1 + rng.below(3)),
        "bidfloor": maybe(rng, |rng| rng.below(20_000_000)),
        "id": format!("deal-{}", rng.below(5000)),
        "wseat": maybe(rng, |rng| (0..1 + rng.below(3)).map(|_| format!("seat-{}", rng.below(90))).collect::<Vec<_>>()),
    }))
}

fn to_json(value: &impl Serialize) -> String {
    serde_json::to_string(value).expect("these types always serialise")
}

fn main() {
    let mut setup = Rng::new(3);
    let requests: Vec<String> = make_pool(COUNT, 1).iter().map(|screen| make_request(&mut setup, screen)).collect();

    run(|i| {
        let mut hash = Hash::default();
        let start = Rng::new(i).below(COUNT);
        for k in 0..3000 {
            let text = &requests[((start + k) % COUNT) as usize];
            let reply = match translate(text, NOW + 60_000 * i64::from(i) + i64::from(k)) {
                Ok(request) => to_json(&request),
                Err(rejection) => to_json(&rejection),
            };
            if i % 8 == 7 {
                hash.add_bytes(reply.as_bytes());
            } else {
                hash.add(reply.len() as u32);
            }
        }
        hash.value()
    });
}
