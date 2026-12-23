use std::cmp::Reverse;
use std::collections::HashMap;

use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

mod ad;
mod xml;

use ad::{Ad, Body, Inline, Linear, Media, Tracking, read_document, write_document};
use xml::{Fault, Style, XmlError};

const CHAINS: usize = 1000;
const POOL_SIZE: u32 = 2000;
const MAX_WRAPPERS: u32 = 5;

const SYSTEMS: [&str; 4] = ["Ad Relay", "Bits & Bids", "Réseau d'écrans", "Open <Screen> Exchange"];
const TITLES: [&str; 8] = [
    "Summer \"sale\": 20% off",
    "Café & bar",
    "Nybagt brød <hver dag>",
    "L'été arrive",
    "Kaffee für 2 €",
    "Grand opening 🎉 on Friday",
    "Winter tyres",
    "Zażółć gęślą jaźń",
];
const ADVERTISERS: [&str; 6] =
    ["Bakery", "Corner Café", "Møbler & Lys", "Tyres > Wheels", "City Zoo", "Farmer's Market"];
const EVENTS: [&str; 5] = ["start", "firstQuartile", "midpoint", "thirdQuartile", "complete"];
const SECONDS: [u32; 4] = [10, 15, 20, 30];
const TYPES: [&str; 4] = ["video/mp4", "video/mp4", "video/webm", "image/jpeg"];
#[rustfmt::skip]
const SIZES: [(u32, u32); 8] = [
    (1080, 1920), (1920, 1080), (768, 1366), (1366, 768), (1280, 720), (540, 960), (2160, 3840), (3840, 2160),
];

struct Request<'a> {
    screen: &'a Screen,
    max_bitrate: u32,
    url: String,
}

struct Play {
    system: String,
    inline: Inline,
    seconds: u32,
    click_through: String,
    media: Media,
}

enum Ending {
    Ok(Play),
    Missing,
    Malformed(Fault),
    Empty,
    Refused,
    TooDeep,
    NoMedia,
}

impl Ending {
    fn number(&self) -> u32 {
        match self {
            Self::Ok(_) => 0,
            Self::Missing => 1,
            Self::Malformed(_) => 2,
            Self::Empty => 3,
            Self::Refused => 4,
            Self::TooDeep => 5,
            Self::NoMedia => 6,
        }
    }

    fn error_code(&self) -> u32 {
        match self {
            Self::Ok(_) => 0,
            Self::Missing => 301,
            Self::Malformed(_) => 100,
            Self::Empty => 303,
            Self::Refused | Self::TooDeep => 302,
            Self::NoMedia => 403,
        }
    }
}

/// What the documents of a chain add up to.
#[derive(Default)]
struct Collected {
    documents: u32,
    impressions: Vec<String>,
    trackings: Vec<Tracking>,
    errors: Vec<String>,
}

// --- The ad server

fn pick<T: Copy>(rng: &mut Rng, from: &[T]) -> T {
    from[rng.below(from.len() as u32) as usize]
}

fn track_url(rng: &mut Rng, kind: &str, id: &str) -> String {
    format!("https://track.example/{kind}?ad={id}&r={:x}", rng.next_u32())
}

fn draw_media(rng: &mut Rng, url: &str) -> Media {
    let kind = pick(rng, &TYPES).into();
    let streaming = rng.below(5) == 0;
    let (width, height) = pick(rng, &SIZES);
    let bitrate = 500 + rng.below(100) * 100;
    Media { kind, streaming, width, height, bitrate, url: format!("{url}?w={width}&h={height}") }
}

/// `next` is the URL a wrapper points to; an inline ad has none.
fn draw_ad(rng: &mut Rng, chain: usize, hop: u32, next: Option<String>) -> Ad {
    let id = format!("{chain}-{hop}");
    let system = pick(rng, &SYSTEMS).into();
    let errors = (0..rng.below(2)).map(|_| track_url(rng, "error", &id) + "&code=[ERRORCODE]").collect();
    let impressions = (0..1 + rng.below(3)).map(|_| track_url(rng, "impression", &id)).collect();
    let trackings = EVENTS.map(|event| Tracking { event: event.into(), url: track_url(rng, event, &id) }).into();
    let mut linear = Linear { trackings, ..Linear::default() };
    if let Some(next) = next {
        let body = Body::Wrapper { next, may_follow: rng.below(20) != 0 };
        return Ad { id, system, errors, impressions, linear, body };
    }
    let title = pick(rng, &TITLES).into();
    let advertiser = pick(rng, &ADVERTISERS).into();
    let body = Body::Inline(Inline { title, advertiser, price_cents: 50 + rng.below(5000) });
    linear.seconds = pick(rng, &SECONDS);
    linear.click_through = track_url(rng, "click", &id);
    linear.media =
        (0..6 + rng.below(8)).map(|k| draw_media(rng, &format!("https://cdn.example/{chain}/{k}"))).collect();
    Ad { id, system, errors, impressions, linear, body }
}

fn damage(mut xml: String, flaw: u32) -> String {
    match flaw {
        2 => {
            xml.truncate(xml.rfind("</Creative>").expect("an inline ad has a creative"));
            xml
        }
        3 => xml.replacen("</AdSystem>", "</AdSytem>", 1),
        4 => xml.replacen("<AdSystem>", "<AdSystem>&nbsp;", 1),
        5 => xml.replacen("bitrate=\"", "bitrate=\"x", 1),
        _ => xml,
    }
}

/// Puts the documents of one chain on the server.
fn publish<'a>(
    server: &mut HashMap<String, String>,
    rng: &mut Rng,
    pool: &'a [Screen],
    chain: usize,
    round: u32,
) -> Request<'a> {
    let url_of = |hop: u32| format!("https://ads.example/v?chain={chain}&hop={hop}&t={round}");
    let screen = &pool[rng.below(POOL_SIZE) as usize];
    let max_bitrate = 4000 + rng.below(8000);
    let few = rng.below(4);
    let wrappers = if rng.below(50) == 0 { 7 } else { few };
    let flaw = rng.below(40);
    for hop in 0..=wrappers {
        let is_last = hop == wrappers;
        let ad = draw_ad(rng, chain, hop, (!is_last).then(|| url_of(hop + 1)));
        let cdata = rng.below(2) == 0;
        let references = rng.below(2) == 0;
        let ad = if is_last && flaw == 1 { None } else { Some(&ad) };
        let xml = write_document(ad, Style { cdata, references });
        if !is_last {
            server.insert(url_of(hop), xml);
        } else if flaw != 0 {
            server.insert(url_of(hop), damage(xml, flaw));
        }
    }
    Request { screen, max_bitrate, url: url_of(0) }
}

// --- Resolving

/// The playable file nearest to the screen in size, then the one with the highest bit rate, then the first.
fn pick_media(media: Vec<Media>, Request { screen, max_bitrate, .. }: &Request) -> Option<Media> {
    media
        .into_iter()
        .filter(|file| file.kind == "video/mp4" && !file.streaming && file.bitrate <= *max_bitrate)
        .filter(|file| (file.height > file.width) == (screen.height > screen.width))
        .min_by_key(|file| {
            (file.width.abs_diff(screen.width) + file.height.abs_diff(screen.height), Reverse(file.bitrate))
        })
}

fn resolve(server: &HashMap<String, String>, request: &Request) -> (Ending, Collected) {
    let mut collected = Collected::default();
    let ending = follow(server, request, &mut collected);
    (ending, collected)
}

fn follow(server: &HashMap<String, String>, request: &Request, collected: &mut Collected) -> Ending {
    let mut url = request.url.clone();
    let mut may_follow = true;
    while collected.documents <= MAX_WRAPPERS {
        let Some(xml) = server.get(&url) else { return Ending::Missing };
        collected.documents += 1;
        let ad = match read_document(xml) {
            Ok(Some(ad)) => ad,
            Ok(None) => return Ending::Empty,
            Err(XmlError { fault, .. }) => return Ending::Malformed(fault),
        };
        let Linear { seconds, click_through, trackings, media } = ad.linear;
        collected.impressions.extend(ad.impressions);
        collected.trackings.extend(trackings);
        collected.errors.extend(ad.errors);
        match ad.body {
            Body::Inline(inline) => {
                let Some(media) = pick_media(media, request) else { return Ending::NoMedia };
                return Ending::Ok(Play { system: ad.system, inline, seconds, click_through, media });
            }
            Body::Wrapper { .. } if !may_follow => return Ending::Refused,
            Body::Wrapper { next, may_follow: more } => {
                may_follow = more;
                url = next;
            }
        }
    }
    Ending::TooDeep
}

fn hash_resolution(hash: &mut Hash, ending: &Ending, collected: &Collected) {
    let Collected { documents, impressions, trackings, errors } = collected;
    hash.add(ending.number());
    hash.add(*documents);
    hash.add(if let Ending::Malformed(fault) = ending { *fault as u32 + 1 } else { 0 });
    hash.add(impressions.len() as u32);
    for url in impressions {
        hash.add_string(url);
    }
    hash.add(trackings.len() as u32);
    for Tracking { event, url } in trackings {
        hash.add_string(event);
        hash.add_string(url);
    }
    let Ending::Ok(Play { system, inline, seconds, click_through, media }) = ending else {
        let code = ending.error_code().to_string();
        hash.add(errors.len() as u32);
        for url in errors {
            hash.add_string(&url.replacen("[ERRORCODE]", &code, 1));
        }
        return;
    };
    hash.add_string(system);
    hash.add_string(&inline.title);
    hash.add_string(&inline.advertiser);
    hash.add(inline.price_cents);
    hash.add(*seconds);
    hash.add_string(click_through);
    hash.add_string(&media.url);
    hash.add(media.bitrate);
}

fn main() {
    let pool = make_pool(POOL_SIZE, 5);

    run(|i| {
        let mut rng = Rng::new(i);
        let mut server = HashMap::new();
        let requests: Vec<Request> = (0..CHAINS).map(|chain| publish(&mut server, &mut rng, &pool, chain, i)).collect();
        let mut hash = Hash::default();
        for request in &requests {
            let (ending, collected) = resolve(&server, request);
            hash_resolution(&mut hash, &ending, &collected);
        }
        hash.value()
    });
}
