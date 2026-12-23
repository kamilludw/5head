use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};
use std::error::Error;

use serde::Serialize;

mod export;

use export::{Booking, Export, Screen, Status};

const PERIOD: Period = Period { from: "2026-11-01", to: "2026-11-30" };
const LATITUDES: std::ops::RangeInclusive<f64> = 45.0..=62.0;
const LONGITUDES: std::ops::RangeInclusive<f64> = -5.0..=25.0;
const MIN_WEEKLY: u32 = 5000;
const MAX_GROUPS: usize = 40;
const TOP_SCREENS: usize = 3;

#[derive(Serialize)]
struct Period {
    from: &'static str,
    to: &'static str,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ScreenResult<'a> {
    code: &'a str,
    name: &'a str,
    city: &'a str,
    size: String,
    bookings: usize,
    revenue_cents: u64,
}

#[derive(Default)]
struct Group<'a> {
    bookings: usize,
    impressions: u64,
    revenue_cents: u64,
    campaigns: HashSet<&'a str>,
    advertisers: HashSet<&'a str>,
    screens: Vec<ScreenResult<'a>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Report<'a> {
    network: &'a str,
    exported_at: &'a str,
    period: Period,
    screens: usize,
    bookings: usize,
    revenue_cents: u64,
    groups: Vec<ReportGroup<'a>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ReportGroup<'a> {
    country: &'a str,
    venue: &'a str,
    screens: usize,
    bookings: usize,
    impressions: u64,
    revenue_cents: u64,
    campaigns: usize,
    advertisers: Vec<&'a str>,
    top: Vec<ScreenResult<'a>>,
}

fn is_wanted(screen: &Screen) -> bool {
    LATITUDES.contains(&screen.place.lat)
        && LONGITUDES.contains(&screen.place.lon)
        && !screen.tags.iter().any(|tag| tag == "dimmed")
        && screen.weekly_impressions >= MIN_WEEKLY
        && screen.closed_until.as_deref().is_none_or(|day| day < PERIOD.from)
}

fn counts(booking: &Booking, screen: &Screen) -> bool {
    matches!(booking.status, Status::Confirmed | Status::Live)
        && booking.from.as_str() <= PERIOD.to
        && booking.to.as_str() >= PERIOD.from
        && booking.cpm_cents >= screen.floor_cents
}

fn group_screens(screens: &[Screen]) -> HashMap<(&str, &str), Group<'_>> {
    let mut groups: HashMap<(&str, &str), Group> = HashMap::new();
    for screen in screens.iter().filter(|screen| is_wanted(screen)) {
        let bookings: Vec<&Booking> = screen.bookings.iter().filter(|booking| counts(booking, screen)).collect();
        if bookings.is_empty() {
            continue;
        }

        let group = groups.entry((&screen.place.country, &screen.venue)).or_default();
        let mut result = ScreenResult {
            code: &screen.code,
            name: &screen.name,
            city: &screen.place.city,
            size: format!("{}x{}", screen.size.width, screen.size.height),
            bookings: bookings.len(),
            revenue_cents: 0,
        };
        for booking in bookings {
            let impressions = (f64::from(screen.weekly_impressions) * booking.share) as u64;
            group.impressions += impressions;
            result.revenue_cents += impressions * booking.cpm_cents / 1000;
            group.campaigns.insert(&booking.campaign);
            group.advertisers.insert(&booking.advertiser);
        }
        group.bookings += result.bookings;
        group.revenue_cents += result.revenue_cents;
        group.screens.push(result);
    }
    groups
}

fn report_group<'a>((country, venue): (&'a str, &'a str), mut group: Group<'a>) -> ReportGroup<'a> {
    let screens = group.screens.len();
    group.screens.sort_unstable_by_key(|screen| (Reverse(screen.revenue_cents), screen.code));
    group.screens.truncate(TOP_SCREENS);
    let mut advertisers: Vec<&str> = group.advertisers.into_iter().collect();
    advertisers.sort_unstable();
    ReportGroup {
        country,
        venue,
        screens,
        bookings: group.bookings,
        impressions: group.impressions,
        revenue_cents: group.revenue_cents,
        campaigns: group.campaigns.len(),
        advertisers,
        top: group.screens,
    }
}

fn make_report(export: &Export) -> Report<'_> {
    let mut groups: Vec<((&str, &str), Group)> = group_screens(&export.screens).into_iter().collect();
    groups.sort_unstable_by_key(|&(place, ref group)| (Reverse(group.revenue_cents), place));
    Report {
        network: &export.network,
        exported_at: &export.exported_at,
        period: PERIOD,
        screens: groups.iter().map(|(_, group)| group.screens.len()).sum(),
        bookings: groups.iter().map(|(_, group)| group.bookings).sum(),
        revenue_cents: groups.iter().map(|(_, group)| group.revenue_cents).sum(),
        groups: groups.into_iter().take(MAX_GROUPS).map(|(place, group)| report_group(place, group)).collect(),
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("usage: cli-query <file>")?;
    let text = std::fs::read_to_string(path)?;
    let export: Export = serde_json::from_str(&text)?;
    println!("{}", serde_json::to_string_pretty(&make_report(&export))?);
    Ok(())
}
