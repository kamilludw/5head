use serde::{Deserialize, Serialize};

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Catalogue {
    pub owner: String,
    pub generated_at: u32,
    pub networks: Vec<Network>,
}

#[derive(Deserialize, Serialize)]
pub struct Network {
    pub id: u32,
    pub name: String,
    pub contact: Contact,
    pub sites: Vec<Site>,
}

#[derive(Deserialize, Serialize)]
pub struct Contact {
    pub email: String,
    pub phone: Option<String>,
}

#[derive(Deserialize, Serialize)]
pub struct Site {
    pub r#ref: String,
    pub address: Address,
    pub venue: String,
    /// Latitude and longitude in millionths of a degree.
    pub position: (i32, i32),
    pub notes: Option<String>,
    pub panels: Vec<Panel>,
}

#[derive(Deserialize, Serialize)]
pub struct Address {
    pub street: String,
    pub zip: Option<String>,
    pub city: String,
    pub country: String,
}

#[derive(Deserialize, Serialize)]
pub struct Panel {
    pub code: String,
    pub label: Option<String>,
    pub size: (u32, u32),
    pub audio: bool,
    pub installed: Option<String>,
    /// Opening and closing hour, Monday first.
    pub hours: Vec<(u32, u32)>,
    pub rates: Vec<Rate>,
    pub weekly: u32,
    pub blocked: Vec<u32>,
    pub tags: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub photos: Option<Vec<Photo>>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Rate {
    pub daypart: Daypart,
    pub cpm: u32,
    pub min_spend: Option<u32>,
}

#[derive(Deserialize, Serialize)]
pub struct Photo {
    pub url: String,
    pub width: u32,
    pub height: u32,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Daypart {
    Morning,
    Day,
    Evening,
    Night,
}

impl Daypart {
    pub const ALL: [Self; 4] = [Self::Morning, Self::Day, Self::Evening, Self::Night];
}
