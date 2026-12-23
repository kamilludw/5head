use serde::Serialize;

use crate::request::{Banner, BidRequest, Deal, Device, Dooh, Imp, Video};

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "snake_case")]
enum Auction {
    FirstPrice,
    SecondPrice,
    Fixed,
}

/// The outgoing dialect.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PartnerRequest {
    request_id: String,
    received_at: i64,
    respond_by: i64,
    auction: Auction,
    currency: &'static str,
    test: bool,
    screen: Screen,
    spots: Vec<Spot>,
    blocked: Blocked,
    sellers: Vec<String>,
    totals: Totals,
}

#[derive(Serialize)]
struct Screen {
    code: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    publisher: Option<String>,
    venue: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    country: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    city: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    lat: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    lon: Option<i64>,
    #[serde(flatten)]
    size: Option<Size>,
}

#[derive(Serialize)]
struct Size {
    resolution: String,
    orientation: Orientation,
}

#[derive(Serialize)]
#[serde(rename_all = "snake_case")]
enum Orientation {
    Portrait,
    Landscape,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Spot {
    spot: String,
    media: Media,
    mimes: Vec<String>,
    seconds: (i64, i64),
    floor_micros: i64,
    impressions_milli: i64,
    play_at: i64,
    open: bool,
    deals: Vec<PartnerDeal>,
}

#[derive(Serialize)]
#[serde(rename_all = "snake_case")]
enum Media {
    Video,
    Image,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct PartnerDeal {
    deal: String,
    floor_micros: i64,
    pricing: Auction,
    seats: Vec<String>,
}

#[derive(Serialize)]
struct Blocked {
    categories: Vec<&'static str>,
    advertisers: Vec<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Totals {
    spots: usize,
    impressions_milli: i64,
    min_spend_micros: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "snake_case")]
enum Reason {
    Malformed,
    MissingId,
    MissingScreen,
    TimeoutTooShort,
    UnsupportedAuction,
    UnsupportedCurrency,
    UnknownVenue,
    NoUsableSpot,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Rejection {
    #[serde(skip_serializing_if = "Option::is_none")]
    request_id: Option<String>,
    rejected: Reason,
}

const MIN_TIMEOUT_MS: i64 = 80;
const NETWORK_MARGIN_MS: i64 = 20;
const DEFAULT_FLOOR_MICROS: i64 = 500_000;

pub fn translate(text: &str, received_at: i64) -> Result<PartnerRequest, Rejection> {
    let reject = |rejected| Err(Rejection { request_id: None, rejected });
    let Ok(request) = serde_json::from_str(text) else { return reject(Reason::Malformed) };
    let BidRequest { id, at, tmax, cur, bcat, badv, test, dooh, device, imp, source } = request;
    let Some(request_id) = id else { return reject(Reason::MissingId) };
    let reject = |rejected| Err(Rejection { request_id: Some(request_id.clone()), rejected });
    let Some(Dooh { id: Some(code), name, venuetype, publisher }) = dooh else {
        return reject(Reason::MissingScreen);
    };
    let timeout = tmax.unwrap_or(300);
    if timeout < MIN_TIMEOUT_MS {
        return reject(Reason::TimeoutTooShort);
    }
    let Some(auction) = auction_of(at.unwrap_or(2)) else { return reject(Reason::UnsupportedAuction) };
    let currency = cur.iter().flatten().next().map_or("EUR", String::as_str);
    if eur_rate(currency).is_none() {
        return reject(Reason::UnsupportedCurrency);
    }
    let Some(venue) = venuetype.iter().flatten().find_map(|name| venue_of(name)) else {
        return reject(Reason::UnknownVenue);
    };

    let Device { w, h, geo } = device.unwrap_or_default();
    let mut size = Size::new(w, h);
    let mut spots = Vec::new();
    for imp in imp.into_iter().flatten() {
        let (w, h) = imp.pixels();
        let Some(spot) = Spot::new(imp, auction, currency, received_at) else { continue };
        spots.push(spot);
        size = size.or_else(|| Size::new(w, h));
    }
    if spots.is_empty() {
        return reject(Reason::NoUsableSpot);
    }

    let geo = geo.unwrap_or_default();
    let nodes = source.and_then(|source| source.schain).map_or_else(Vec::new, |chain| chain.nodes);
    Ok(PartnerRequest {
        request_id,
        received_at,
        respond_by: received_at + timeout - NETWORK_MARGIN_MS,
        auction,
        currency: "EUR",
        test: test == Some(1),
        screen: Screen {
            code,
            name,
            publisher: publisher.and_then(|publisher| publisher.id),
            venue,
            country: geo.country.as_deref().and_then(country_of),
            city: geo.city,
            lat: geo.lat,
            lon: geo.lon,
            size,
        },
        totals: Totals {
            spots: spots.len(),
            impressions_milli: spots.iter().map(|spot| spot.impressions_milli).sum(),
            min_spend_micros: spots.iter().map(|spot| scale(spot.floor_micros, spot.impressions_milli)).sum(),
        },
        spots,
        blocked: Blocked {
            categories: blocked_categories(&bcat.unwrap_or_default()),
            advertisers: badv.unwrap_or_default(),
        },
        sellers: nodes.iter().map(|node| format!("{}/{}", node.asi, node.sid)).collect(),
    })
}

impl Imp {
    fn pixels(&self) -> (Option<i64>, Option<i64>) {
        match (&self.video, &self.banner) {
            (Some(video), _) => (video.w, video.h),
            (None, Some(banner)) => (banner.w, banner.h),
            (None, None) => (None, None),
        }
    }
}

impl Size {
    fn new(width: Option<i64>, height: Option<i64>) -> Option<Self> {
        let (width, height) = (width?, height?);
        let orientation = if height > width { Orientation::Portrait } else { Orientation::Landscape };
        Some(Self { resolution: format!("{width}x{height}"), orientation })
    }
}

impl Spot {
    /// `None` if the spot is not usable.
    fn new(imp: Imp, auction: Auction, currency: &str, received_at: i64) -> Option<Self> {
        let (media, mimes, seconds) = match (imp.video, imp.banner) {
            (Some(Video { mimes, minduration, maxduration, .. }), _) => {
                (Media::Video, mimes, (minduration.unwrap_or(5), maxduration.unwrap_or(15)))
            }
            (None, Some(Banner { mimes, .. })) => (Media::Image, mimes, (5, 15)),
            (None, None) => return None,
        };
        let rate = eur_rate(imp.bidfloorcur.as_deref().unwrap_or(currency))?;
        if imp.bidfloor.is_some_and(|floor| floor < 0) || seconds.0 > seconds.1 {
            return None;
        }
        let floor_micros = imp.bidfloor.map_or(DEFAULT_FLOOR_MICROS, |floor| scale(floor, rate));
        let pmp = imp.pmp.unwrap_or_default();
        Some(Self {
            spot: imp.id,
            media,
            mimes,
            seconds,
            floor_micros,
            impressions_milli: imp.qty.map_or(1000, |qty| qty.multiplier),
            play_at: imp.dt.map_or(received_at + 60_000, |seconds| seconds * 1000),
            open: pmp.private_auction != Some(1),
            deals: pmp
                .deals
                .into_iter()
                .flatten()
                .map(|deal| PartnerDeal::new(deal, auction, rate, floor_micros))
                .collect(),
        })
    }
}

impl PartnerDeal {
    fn new(Deal { id, bidfloor, at, wseat }: Deal, auction: Auction, rate: i64, spot_floor: i64) -> Self {
        Self {
            deal: id,
            floor_micros: bidfloor.map_or(spot_floor, |floor| scale(floor, rate)),
            pricing: at.and_then(auction_of).unwrap_or(auction),
            seats: wseat.unwrap_or_default(),
        }
    }
}

/// `a * b / 1_000_000`, rounded down for positive numbers.
fn scale(a: i64, b: i64) -> i64 {
    a * b / 1_000_000
}

fn blocked_categories(codes: &[String]) -> Vec<&'static str> {
    let mut categories = Vec::new();
    for code in codes {
        let group = code.split_once('-').map_or(code.as_str(), |(group, _)| group);
        if let Some(category) = category_of(group)
            && !categories.contains(&category)
        {
            categories.push(category);
        }
    }
    categories
}

fn auction_of(code: i64) -> Option<Auction> {
    match code {
        1 => Some(Auction::FirstPrice),
        2 => Some(Auction::SecondPrice),
        3 => Some(Auction::Fixed),
        _ => None,
    }
}

fn eur_rate(currency: &str) -> Option<i64> {
    match currency {
        "EUR" => Some(1_000_000),
        "GBP" => Some(1_172_000),
        "DKK" => Some(134_000),
        "NOK" => Some(85_300),
        "SEK" => Some(88_100),
        _ => None,
    }
}

fn venue_of(name: &str) -> Option<&'static str> {
    Some(match name {
        "transit.airports" => "airport",
        "transit.buses.shelter" => "bus_shelter",
        "transit.subway" => "metro",
        "transit.train_stations" => "rail",
        "retail.gas_stations" => "petrol",
        "retail.grocery" => "supermarket",
        "retail.malls" => "mall",
        "retail.convenience" => "retail",
        "outdoor.urban_panels" => "street",
        "health.gyms" => "gym",
        "education.colleges" => "university",
        "office.lobbies" => "office",
        "leisure.bars" => "pub",
        "leisure.cafes" => "cafe",
        "leisure.cinemas" => "cinema",
        "leisure.stadiums" => "stadium",
        _ => return None,
    })
}

fn country_of(code: &str) -> Option<&'static str> {
    Some(match code {
        "AUT" => "AT",
        "BEL" => "BE",
        "DNK" => "DK",
        "EST" => "EE",
        "ESP" => "ES",
        "FIN" => "FI",
        "FRA" => "FR",
        "GBR" => "GB",
        "IRL" => "IE",
        "NLD" => "NL",
        "NOR" => "NO",
        "SWE" => "SE",
        _ => return None,
    })
}

fn category_of(group: &str) -> Option<&'static str> {
    Some(match group {
        "IAB7" => "health",
        "IAB8" => "alcohol",
        "IAB9" => "gambling",
        "IAB11" => "politics",
        "IAB14" => "dating",
        "IAB23" => "religion",
        "IAB25" => "adult",
        _ => return None,
    })
}
