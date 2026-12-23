use serde::Deserialize;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Export {
    pub network: String,
    pub exported_at: String,
    pub screens: Vec<Screen>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Screen {
    pub code: String,
    pub name: String,
    pub place: Place,
    pub venue: String,
    pub size: Size,
    pub floor_cents: u64,
    pub weekly_impressions: u32,
    pub closed_until: Option<String>,
    pub tags: Vec<String>,
    pub bookings: Vec<Booking>,
}

#[derive(Deserialize)]
pub struct Place {
    pub country: String,
    pub city: String,
    pub lat: f64,
    pub lon: f64,
}

#[derive(Deserialize)]
pub struct Size {
    pub width: u32,
    pub height: u32,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Booking {
    pub campaign: String,
    pub advertiser: String,
    pub status: Status,
    pub from: String,
    pub to: String,
    pub share: f64,
    pub cpm_cents: u64,
}

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "camelCase")]
pub enum Status {
    Draft,
    Confirmed,
    Live,
    Cancelled,
}
