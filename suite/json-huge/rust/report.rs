use std::cmp::Reverse;
use std::collections::HashMap;
use std::ops::AddAssign;

use serde::Serialize;

use crate::catalogue::{Catalogue, Daypart, Network, Panel, Photo, Site};

pub struct Query {
    pub min_weekly: u32,
    pub excluded_venue: &'static str,
    pub budget: u32,
    pub markup_pct: u32,
}

#[derive(Clone, Copy, Default, Serialize)]
struct Totals {
    panels: u32,
    weekly: u64,
}

impl AddAssign for Totals {
    fn add_assign(&mut self, other: Self) {
        self.panels += other.panels;
        self.weekly += other.weekly;
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Report<'a> {
    owner: &'a str,
    generated_at: u32,
    #[serde(flatten)]
    totals: Totals,
    countries: Vec<CountryGroup<'a>>,
    networks: Vec<NetworkSummary<'a>>,
}

#[derive(Serialize)]
struct CountryGroup<'a> {
    country: &'a str,
    #[serde(flatten)]
    totals: Totals,
    cities: Vec<CityGroup<'a>>,
}

#[derive(Serialize)]
struct CityGroup<'a> {
    city: &'a str,
    #[serde(flatten)]
    totals: Totals,
    venues: Vec<VenueGroup<'a>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct VenueGroup<'a> {
    venue: &'a str,
    #[serde(flatten)]
    totals: Totals,
    #[serde(skip_serializing_if = "Option::is_none")]
    lowest_cpm: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    highest_cpm: Option<u32>,
    items: Vec<Item<'a>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Item<'a> {
    id: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    title: Option<&'a str>,
    network: u32,
    site: &'a str,
    street: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    zip: Option<&'a str>,
    lat: i32,
    lon: i32,
    width: u32,
    height: u32,
    orientation: Orientation,
    audio: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    since: Option<&'a str>,
    open_hours: u32,
    weekly: u32,
    blocked_mask: u32,
    cpm: Cpms,
    #[serde(skip_serializing_if = "<[_]>::is_empty")]
    tags: &'a [String],
    #[serde(skip_serializing_if = "Option::is_none")]
    photo: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    notes: Option<&'a str>,
}

#[derive(Serialize)]
#[serde(rename_all = "lowercase")]
enum Orientation {
    Portrait,
    Landscape,
}

#[derive(Default, Serialize)]
struct Cpms {
    #[serde(skip_serializing_if = "Option::is_none")]
    morning: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    day: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    evening: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    night: Option<u32>,
}

#[derive(Serialize)]
struct NetworkSummary<'a> {
    id: u32,
    name: &'a str,
    email: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    phone: Option<&'a str>,
    sites: usize,
    #[serde(flatten)]
    totals: Totals,
}

type ByVenue<'a> = HashMap<&'a str, Vec<Item<'a>>>;
type ByCity<'a> = HashMap<&'a str, ByVenue<'a>>;

pub fn make_report<'a>(catalogue: &'a Catalogue, query: &Query) -> Report<'a> {
    let mut by_country: HashMap<&str, ByCity> = HashMap::new();
    let mut networks = Vec::new();
    for network in &catalogue.networks {
        let mut totals = Totals::default();
        for site in &network.sites {
            if site.venue == query.excluded_venue {
                continue;
            }
            for panel in &site.panels {
                if panel.weekly < query.min_weekly {
                    continue;
                }
                totals += Totals { panels: 1, weekly: panel.weekly.into() };
                let by_city = by_country.entry(&site.address.country).or_default();
                let by_venue = by_city.entry(&site.address.city).or_default();
                by_venue.entry(&site.venue).or_default().push(Item::new(network, site, panel, query));
            }
        }
        networks.push(NetworkSummary {
            id: network.id,
            name: &network.name,
            email: &network.contact.email,
            phone: network.contact.phone.as_deref(),
            sites: network.sites.len(),
            totals,
        });
    }
    networks.sort_unstable_by_key(|n| (Reverse(n.totals.weekly), n.id));

    let mut totals = Totals::default();
    let mut countries = Vec::new();
    for (country, by_city) in sorted_entries(by_country) {
        let group = CountryGroup::new(country, by_city);
        totals += group.totals;
        countries.push(group);
    }
    Report { owner: &catalogue.owner, generated_at: catalogue.generated_at, totals, countries, networks }
}

impl<'a> CountryGroup<'a> {
    fn new(country: &'a str, by_city: ByCity<'a>) -> Self {
        let mut group = Self { country, totals: Totals::default(), cities: Vec::new() };
        for (city, by_venue) in sorted_entries(by_city) {
            let city = CityGroup::new(city, by_venue);
            group.totals += city.totals;
            group.cities.push(city);
        }
        group
    }
}

impl<'a> CityGroup<'a> {
    fn new(city: &'a str, by_venue: ByVenue<'a>) -> Self {
        let mut group = Self { city, totals: Totals::default(), venues: Vec::new() };
        for (venue, items) in sorted_entries(by_venue) {
            let venue = VenueGroup::new(venue, items);
            group.totals += venue.totals;
            group.venues.push(venue);
        }
        group
    }
}

impl<'a> VenueGroup<'a> {
    fn new(venue: &'a str, mut items: Vec<Item<'a>>) -> Self {
        items.sort_unstable_by_key(|item| (Reverse(item.weekly), item.id));
        let mut totals = Totals::default();
        let mut lowest_cpm = None;
        let mut highest_cpm = None;
        for item in &items {
            totals += Totals { panels: 1, weekly: item.weekly.into() };
            let Cpms { morning, day, evening, night } = item.cpm;
            for cpm in [morning, day, evening, night].into_iter().flatten() {
                lowest_cpm = Some(lowest_cpm.map_or(cpm, |lowest: u32| lowest.min(cpm)));
                highest_cpm = highest_cpm.max(Some(cpm));
            }
        }
        Self { venue, totals, lowest_cpm, highest_cpm, items }
    }
}

impl<'a> Item<'a> {
    fn new(network: &Network, site: &'a Site, panel: &'a Panel, query: &Query) -> Self {
        let (lat, lon) = site.position;
        let (width, height) = panel.size;
        let mut cpm = Cpms::default();
        for rate in &panel.rates {
            if rate.min_spend.unwrap_or(0) > query.budget {
                continue;
            }
            let price = Some(rate.cpm * (100 + query.markup_pct) / 100);
            match rate.daypart {
                Daypart::Morning => cpm.morning = price,
                Daypart::Day => cpm.day = price,
                Daypart::Evening => cpm.evening = price,
                Daypart::Night => cpm.night = price,
            }
        }
        Self {
            id: &panel.code,
            title: panel.label.as_deref(),
            network: network.id,
            site: &site.r#ref,
            street: &site.address.street,
            zip: site.address.zip.as_deref(),
            lat,
            lon,
            width,
            height,
            orientation: if height > width { Orientation::Portrait } else { Orientation::Landscape },
            audio: panel.audio,
            since: panel.installed.as_deref(),
            open_hours: panel.hours.iter().map(|(open, close)| close - open).sum(),
            weekly: panel.weekly,
            blocked_mask: panel.blocked.iter().fold(0, |mask, category| mask | 1 << category),
            cpm,
            tags: &panel.tags,
            photo: panel.photos.as_deref().and_then(largest).map(|photo| photo.url.as_str()),
            notes: site.notes.as_deref(),
        }
    }
}

/// The first of equals.
fn largest(photos: &[Photo]) -> Option<&Photo> {
    photos.iter().rev().max_by_key(|photo| photo.width * photo.height)
}

fn sorted_entries<V>(map: HashMap<&str, V>) -> Vec<(&str, V)> {
    let mut entries: Vec<_> = map.into_iter().collect();
    entries.sort_unstable_by_key(|(key, _)| *key);
    entries
}
