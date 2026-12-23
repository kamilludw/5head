use lib::pool::{CATEGORY_COUNT, COUNTRIES, Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};

const SLOTS_PER_HOUR: u32 = 360;
const FLIGHT_DAYS: u32 = 28;
/// Percent of an hour that may be sold; the rest is for house content.
const MAX_SOLD: u32 = 95;
/// Limits what a campaign held back by separation rules can catch up on.
const MAX_CREDIT: i32 = 300;
/// Slots between two plays of one category.
const CATEGORY_GAP: u32 = 4;
const HOUSE: u32 = 0;
const HOUSE_CREATIVES: u32 = 8;

const ALL_WEEK: u32 = 0b111_1111;
const WEEKDAYS: u32 = 0b001_1111;
const WEEKEND: u32 = 0b110_0000;
const WEEK_PATTERNS: [u32; 4] = [ALL_WEEK, ALL_WEEK, WEEKDAYS, WEEKEND];
const DAYPARTS: [u32; 6] =
    [hours(0, 24), hours(6, 10), hours(11, 14), hours(16, 20), hours(7, 10) | hours(16, 19), hours(20, 24)];

struct Campaign {
    id: u32,
    category: u32,
    countries: [&'static str; 3],
    avoided_venue: &'static str,
    first_day: u32,
    last_day: u32,
    /// Bit 0 is Monday.
    weekdays: u32,
    /// Bit `h` is the hour from `h`:00.
    hours: u32,
    share: u32,
    spot_slots: u32,
    gap: u32,
    creatives: u32,
}

struct Booking<'a> {
    campaign: &'a Campaign,
    credit: i32,
    /// First slot at which it may play again.
    ready_at: u32,
    plays: u32,
}

struct Play {
    slot: u32,
    campaign: u32,
    creative: u32,
}

/// Bits for the hours from `from` until `to`.
const fn hours(from: u32, to: u32) -> u32 {
    ((1 << (to - from)) - 1) << from
}

impl Campaign {
    fn draw(rng: &mut Rng, id: u32) -> Self {
        let category = rng.below(CATEGORY_COUNT);
        let countries = std::array::from_fn(|_| COUNTRIES[rng.below(12) as usize]);
        let avoided_venue = VENUES[rng.below(16) as usize];
        let first_day = rng.below(FLIGHT_DAYS);
        Self {
            id,
            category,
            countries,
            avoided_venue,
            first_day,
            last_day: first_day + 6 + rng.below(FLIGHT_DAYS),
            weekdays: WEEK_PATTERNS[rng.below(4) as usize],
            hours: DAYPARTS[rng.below(DAYPARTS.len() as u32) as usize],
            share: 4 + rng.below(14),
            spot_slots: 1 + rng.below(3),
            gap: 2 + rng.below(8),
            creatives: 1 + rng.below(4),
        }
    }

    fn may_run(&self, screen: &Screen, day: u32) -> bool {
        self.countries.contains(&screen.country.as_str())
            && self.avoided_venue != screen.venue
            && (screen.blocked_categories >> self.category) & 1 == 0
            && (self.first_day..=self.last_day).contains(&day)
            && (self.weekdays >> (day % 7)) & 1 == 1
    }

    fn is_active(&self, hour: u32) -> bool {
        (self.hours >> hour) & 1 == 1
    }

    fn count_open_hours(&self, screen: &Screen) -> u32 {
        (screen.open_hour..screen.close_hour).filter(|&hour| self.is_active(hour)).count() as u32
    }
}

fn book<'a>(campaigns: &'a [Campaign], screen: &Screen, day: u32) -> Vec<Booking<'a>> {
    let open = hours(screen.open_hour, screen.close_hour);
    let mut sold = [0; 24];
    let mut bookings = Vec::new();
    for campaign in campaigns {
        let active = campaign.hours & open;
        if active == 0 || !campaign.may_run(screen, day) {
            continue;
        }
        let sold_out = |(hour, share): (usize, &u32)| (active >> hour) & 1 == 1 && share + campaign.share > MAX_SOLD;
        if sold.iter().enumerate().any(sold_out) {
            continue;
        }
        for (hour, share) in sold.iter_mut().enumerate() {
            if (active >> hour) & 1 == 1 {
                *share += campaign.share;
            }
        }
        bookings.push(Booking { campaign, credit: 0, ready_at: 0, plays: 0 });
    }
    bookings
}

fn next_due(active: &[&mut Booking], slot: u32, end: u32, category_ready_at: &[u32]) -> Option<usize> {
    let mut best: Option<usize> = None;
    for (k, b) in active.iter().enumerate() {
        if b.credit < 0 || best.is_some_and(|best| b.credit <= active[best].credit) {
            continue;
        }
        let c = b.campaign;
        if slot + c.spot_slots > end || slot < b.ready_at || slot < category_ready_at[c.category as usize] {
            continue;
        }
        best = Some(k);
    }
    best
}

fn build_playlist(screen: &Screen, bookings: &mut [Booking]) -> Vec<Play> {
    let mut playlist = Vec::new();
    let mut category_ready_at = [0; CATEGORY_COUNT as usize];
    let mut house_plays = 0;
    for hour in screen.open_hour..screen.close_hour {
        let mut active: Vec<&mut Booking> = bookings.iter_mut().filter(|b| b.campaign.is_active(hour)).collect();
        let end = (hour + 1) * SLOTS_PER_HOUR;
        let mut slot = hour * SLOTS_PER_HOUR;
        while slot < end {
            let due = next_due(&active, slot, end, &category_ready_at);
            let length = due.map_or(1, |k| active[k].campaign.spot_slots);
            for b in &mut active {
                b.credit = (b.credit + (b.campaign.share * length) as i32).min(MAX_CREDIT);
            }
            if let Some(k) = due {
                let b = &mut active[k];
                let c = b.campaign;
                playlist.push(Play { slot, campaign: c.id, creative: b.plays % c.creatives });
                b.plays += 1;
                b.credit -= 100 * length as i32;
                b.ready_at = slot + length + c.gap;
                category_ready_at[c.category as usize] = slot + length + CATEGORY_GAP;
            } else {
                playlist.push(Play { slot, campaign: HOUSE, creative: house_plays % HOUSE_CREATIVES });
                house_plays += 1;
            }
            slot += length;
        }
    }
    playlist
}

fn main() {
    let pool = make_pool(3_000, 2);
    let mut campaign_rng = Rng::new(11);
    let campaigns: Vec<Campaign> = (1..=400).map(|id| Campaign::draw(&mut campaign_rng, id)).collect();

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        let day = 14 + rng.below(14);
        let mut sold_hundredths = vec![0; campaigns.len() + 1];
        let mut played_slots = vec![0; campaigns.len() + 1];
        for _ in 0..150 {
            let screen = &pool[rng.below(pool.len() as u32) as usize];
            let mut bookings = book(&campaigns, screen, day);
            for play in build_playlist(screen, &mut bookings) {
                hash.add(play.slot);
                hash.add(play.campaign);
                hash.add(play.creative);
            }
            for Booking { campaign: c, plays, .. } in &bookings {
                sold_hundredths[c.id as usize] += c.share * c.count_open_hours(screen) * SLOTS_PER_HOUR;
                played_slots[c.id as usize] += plays * c.spot_slots;
            }
        }
        for c in &campaigns {
            hash.add(sold_hundredths[c.id as usize]);
            hash.add(played_slots[c.id as usize]);
        }
        hash.value()
    });
}
