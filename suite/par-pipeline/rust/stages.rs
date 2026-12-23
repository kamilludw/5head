use std::collections::{HashMap, HashSet};

use lib::Rng;
use lib::pool::{Screen, hourly_impressions};

use crate::{BLOCK_LINES, CAMPAIGNS, campaign_name, format_signature, sign};

#[rustfmt::skip]
const ADVERTISERS: [&str; 10] = [
    "Burger Barn", "City Theatre", "Fjord Water", "Lumen Energy", "Nordic Air",
    "Oak Bank", "Pixel Phones", "Swift Parcels", "Tiger Cola", "Vela Optics",
];
const DAYPARTS: [&str; 4] = ["night", "morning", "day", "evening"];

#[derive(Default)]
pub struct Rejects {
    pub unreadable: u32,
    pub forged: u32,
    pub unknown: u32,
}

pub struct Batch<T> {
    plays: Vec<T>,
    rejects: Rejects,
}

pub struct Play<'a> {
    id: u32,
    time: u32,
    screen: &'a str,
    campaign: &'a str,
    shown_ms: u32,
    is_ok: bool,
    signature: &'a str,
}

pub struct EnrichedPlay<'a> {
    id: u32,
    time: u32,
    screen: &'a str,
    campaign: &'a str,
    advertiser: &'a str,
    country: &'a str,
    venue: &'a str,
    daypart: &'a str,
    is_qualified: bool,
    impressions: u32,
    revenue_cents: u32,
}

pub fn parse_block(text: &str, block: u32) -> Batch<Play<'_>> {
    let mut batch = Batch { plays: Vec::new(), rejects: Rejects::default() };
    for (id, line) in (block * BLOCK_LINES..).zip(text.split('\n')) {
        match parse_play(line, id) {
            Some(play) => batch.plays.push(play),
            None => batch.rejects.unreadable += 1,
        }
    }
    batch
}

fn parse_play(line: &str, id: u32) -> Option<Play<'_>> {
    let fields: Vec<&str> = line.split('|').collect();
    let [time, screen, campaign, shown_ms, status @ ("ok" | "failed"), signature] = fields[..] else { return None };
    if signature.len() != 8 {
        return None;
    }
    Some(Play {
        id,
        time: time.parse().ok()?,
        screen,
        campaign,
        shown_ms: shown_ms.parse().ok()?,
        is_ok: status == "ok",
        signature,
    })
}

struct Campaign {
    advertiser: &'static str,
    cpm_cents: u32,
    min_shown_ms: u32,
}

/// What plays are looked up in.
pub struct Tables<'a> {
    screens: HashMap<&'a str, (&'a Screen, Vec<i32>)>,
    campaigns: HashMap<String, Campaign>,
}

impl<'a> Tables<'a> {
    pub fn new(screens: &'a [Screen]) -> Self {
        let mut rng = Rng::new(2);
        let mut make_campaign = || Campaign {
            advertiser: ADVERTISERS[rng.below(ADVERTISERS.len() as u32) as usize],
            cpm_cents: 200 + rng.below(1800),
            min_shown_ms: 2000 + rng.below(6000),
        };
        Self {
            screens: screens.iter().map(|s| (s.code.as_str(), (s, hourly_impressions(s)))).collect(),
            campaigns: (0..CAMPAIGNS).map(|n| (campaign_name(n), make_campaign())).collect(),
        }
    }

    pub fn enrich<'p>(&'p self, batch: Batch<Play<'p>>) -> Batch<EnrichedPlay<'p>> {
        let mut enriched = Batch { plays: Vec::new(), rejects: batch.rejects };
        for play in batch.plays {
            if format_signature(sign(play.screen, play.campaign, play.time, play.shown_ms)) != play.signature {
                enriched.rejects.forged += 1;
                continue;
            }
            let (Some((screen, hourly)), Some(campaign)) =
                (self.screens.get(play.screen), self.campaigns.get(play.campaign))
            else {
                enriched.rejects.unknown += 1;
                continue;
            };
            // 1970 began on a Thursday; the week of the table begins on Monday.
            let hour = (play.time as usize / 3600 + 72) % 168;
            let impressions = hourly[hour] as u32 * play.shown_ms / 60_000;
            let is_qualified = play.is_ok && play.shown_ms >= campaign.min_shown_ms;
            enriched.plays.push(EnrichedPlay {
                id: play.id,
                time: play.time,
                screen: play.screen,
                campaign: play.campaign,
                advertiser: campaign.advertiser,
                country: &screen.country,
                venue: &screen.venue,
                daypart: DAYPARTS[hour % 24 / 6],
                is_qualified,
                impressions,
                revenue_cents: if is_qualified { impressions * campaign.cpm_cents / 1000 } else { 0 },
            });
        }
        enriched
    }
}

#[derive(Default)]
pub struct PlaceTotals {
    pub plays: u32,
    pub qualified: u32,
    pub impressions: u32,
    pub revenue_cents: u32,
}

#[derive(Default)]
pub struct LastPlay<'a> {
    time: u32,
    pub id: u32,
    pub screen: &'a str,
}

#[derive(Default)]
pub struct CampaignTotals<'a> {
    pub advertiser: &'a str,
    pub plays: u32,
    pub revenue_cents: u32,
    pub screens: HashSet<&'a str>,
    pub last: LastPlay<'a>,
}

#[derive(Default)]
pub struct Totals<'a> {
    pub rejects: Rejects,
    pub places: HashMap<String, PlaceTotals>,
    pub campaigns: HashMap<&'a str, CampaignTotals<'a>>,
}

impl<'a> Totals<'a> {
    pub fn add(&mut self, Batch { plays, rejects }: Batch<EnrichedPlay<'a>>) {
        self.rejects.unreadable += rejects.unreadable;
        self.rejects.forged += rejects.forged;
        self.rejects.unknown += rejects.unknown;
        for play in plays {
            let place = self.places.entry(format!("{}/{}/{}", play.country, play.venue, play.daypart)).or_default();
            place.plays += 1;
            place.qualified += u32::from(play.is_qualified);
            place.impressions += play.impressions;
            place.revenue_cents += play.revenue_cents;

            let campaign = self.campaigns.entry(play.campaign).or_default();
            campaign.advertiser = play.advertiser;
            campaign.plays += 1;
            campaign.revenue_cents += play.revenue_cents;
            campaign.screens.insert(play.screen);
            if (play.time, play.id) > (campaign.last.time, campaign.last.id) {
                campaign.last = LastPlay { time: play.time, id: play.id, screen: play.screen };
            }
        }
    }
}
