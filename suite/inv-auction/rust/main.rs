use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};

use lib::pool::{COUNTRIES, Screen, TAGS, VENUES, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const REQUESTS_PER_DAY: u32 = 60_000;
const SECONDS_PER_DAY: u32 = 86_400;
const PACING_INTERVAL: u32 = 900;
/// A pacing rate is out of this many.
const FULL_RATE: u32 = 1000;
/// How many plays on a screen keep a competitor away.
const SEPARATION: usize = 3;

/// A screen with what to expect in each hour of the week.
struct Site {
    screen: Screen,
    hourly: Vec<i32>,
}

struct Request<'a> {
    second: u32,
    hour: u32,
    screen: &'a Screen,
    audience: u32,
}

enum Rule {
    AllOf(Vec<Rule>),
    AnyOf(Vec<Rule>),
    Not(Box<Rule>),
    HasTag(&'static str),
    /// `to` is exclusive; the span may run past midnight.
    Hours {
        from: u32,
        to: u32,
    },
    Portrait,
    MinAudience(u32),
}

impl Rule {
    fn matches(&self, request: &Request) -> bool {
        match self {
            Self::AllOf(rules) => rules.iter().all(|part| part.matches(request)),
            Self::AnyOf(rules) => rules.iter().any(|part| part.matches(request)),
            Self::Not(rule) => !rule.matches(request),
            Self::HasTag(tag) => request.screen.tags.iter().any(|t| t == tag),
            Self::Hours { from, to } if from < to => (*from..*to).contains(&request.hour),
            Self::Hours { from, to } => request.hour >= *from || request.hour < *to,
            Self::Portrait => request.screen.height > request.screen.width,
            Self::MinAudience(audience) => request.audience >= *audience,
        }
    }

    fn draw_tag(rng: &mut Rng) -> Self {
        Self::HasTag(TAGS[rng.below(32) as usize])
    }

    fn draw(rng: &mut Rng) -> Self {
        let mut rules = Vec::new();
        if rng.below(2) == 0 {
            let from = rng.below(24);
            rules.push(Self::Hours { from, to: (from + 6 + rng.below(12)) % 24 });
        }
        if rng.below(3) == 0 {
            let count = 4 + rng.below(8);
            rules.push(Self::AnyOf((0..count).map(|_| Self::draw_tag(rng)).collect()));
        }
        if rng.below(3) == 0 {
            rules.push(Self::Not(Box::new(Self::draw_tag(rng))));
        }
        if rng.below(4) == 0 {
            rules.push(Self::Portrait);
        }
        if rng.below(3) == 0 {
            rules.push(Self::MinAudience(rng.below(12)));
        }
        Self::AllOf(rules)
    }
}

struct Campaign {
    id: u32,
    advertiser: u32,
    category: u32,
    bid_cents: u32,
    /// Percent added to the bid in peak hours.
    peak_boost: u32,
    budget: u64,
    /// Plays a day.
    cap_per_screen: u32,
    /// Bit `d` is set if the campaign runs on weekday `d`.
    weekdays: u32,
    countries: Vec<&'static str>,
    venues: Vec<&'static str>,
    rule: Rule,
}

fn is_peak(hour: u32) -> bool {
    matches!(hour, 7..9 | 16..19)
}

impl Campaign {
    fn draw(rng: &mut Rng, id: u32) -> Self {
        let advertiser = 1 + rng.below(120);
        // Struct fields are evaluated in the order written, which is the order the other languages draw in.
        Self {
            id,
            advertiser,
            category: advertiser % 24,
            bid_cents: 200 + rng.below(2300),
            peak_boost: rng.below(50),
            budget: u64::from(20 + rng.below(200)) * 50_000,
            cap_per_screen: 1 + rng.below(6),
            weekdays: 1 + rng.below(127),
            countries: COUNTRIES.into_iter().filter(|_| rng.below(4) == 0).collect(),
            venues: VENUES.into_iter().filter(|_| rng.below(3) == 0).collect(),
            rule: Rule::draw(rng),
        }
    }

    fn bid_at(&self, hour: u32) -> u32 {
        if is_peak(hour) { self.bid_cents * (100 + self.peak_boost) / 100 } else { self.bid_cents }
    }
}

#[derive(Clone, Copy)]
enum Rejection {
    Blocked,
    Targeting,
    Floor,
    Budget,
    Pacing,
    Frequency,
    Separation,
}

const REJECTIONS: usize = Rejection::Separation as usize + 1;

struct Play<'a> {
    hour: u32,
    screen: &'a Screen,
    campaign: &'a Campaign,
    audience: u32,
    cost: u64,
}

/// One campaign's day.
struct Flight<'a> {
    campaign: &'a Campaign,
    rate: u32,
    plays: u32,
    audience: u32,
    spent: u64,
    rejections: [u32; REJECTIONS],
}

impl<'a> Flight<'a> {
    fn new(campaign: &'a Campaign) -> Self {
        Self { campaign, rate: FULL_RATE, plays: 0, audience: 0, spent: 0, rejections: [0; REJECTIONS] }
    }

    fn can_afford(&self, cost: u64) -> bool {
        self.spent + cost <= self.campaign.budget
    }

    fn record(&mut self, play: &Play) {
        self.plays += 1;
        self.audience += play.audience;
        self.spent += play.cost;
    }
}

/// What has played on one screen today.
#[derive(Default)]
struct ScreenHistory<'a> {
    plays_by_campaign: HashMap<u32, u32>,
    /// Latest first.
    recent: Vec<&'a Campaign>,
}

impl<'a> ScreenHistory<'a> {
    fn plays_of(&self, campaign: &Campaign) -> u32 {
        self.plays_by_campaign.get(&campaign.id).copied().unwrap_or(0)
    }

    fn is_separate(&self, campaign: &Campaign) -> bool {
        self.recent.iter().enumerate().all(|(ago, played)| {
            played.category != campaign.category || (played.advertiser == campaign.advertiser && ago > 0)
        })
    }

    fn record(&mut self, campaign: &'a Campaign) {
        *self.plays_by_campaign.entry(campaign.id).or_default() += 1;
        self.recent.insert(0, campaign);
        self.recent.truncate(SEPARATION);
    }
}

/// Finds the campaigns that target a country and venue, as positions in the campaign list.
struct TargetingIndex {
    by_country: HashMap<&'static str, HashMap<&'static str, Vec<usize>>>,
}

impl TargetingIndex {
    fn new(campaigns: &[Campaign], weekday: u32) -> Self {
        let mut by_country: HashMap<_, HashMap<_, Vec<_>>> = HashMap::new();
        for (position, campaign) in campaigns.iter().enumerate() {
            if (campaign.weekdays >> weekday) & 1 == 0 {
                continue;
            }
            for &country in &campaign.countries {
                let by_venue = by_country.entry(country).or_default();
                for &venue in &campaign.venues {
                    by_venue.entry(venue).or_default().push(position);
                }
            }
        }
        Self { by_country }
    }

    fn find(&self, screen: &Screen) -> &[usize] {
        self.by_country
            .get(screen.country.as_str())
            .and_then(|by_venue| by_venue.get(screen.venue.as_str()))
            .map_or(&[], Vec::as_slice)
    }
}

/// Holds back campaigns that spend faster than the day passes.
struct Pacer {
    rng: Rng,
    next_review: u32,
}

impl Pacer {
    fn admits(&mut self, flight: &Flight) -> bool {
        self.rng.below(FULL_RATE) < flight.rate
    }

    fn review(&mut self, second: u32, flights: &mut [Flight]) {
        while second >= self.next_review {
            for flight in flights.iter_mut() {
                let is_ahead =
                    flight.spent * u64::from(SECONDS_PER_DAY) > flight.campaign.budget * u64::from(self.next_review);
                flight.rate =
                    if is_ahead { (flight.rate * 8 / 10).max(10) } else { (flight.rate * 11 / 10 + 1).min(FULL_RATE) };
            }
            self.next_review += PACING_INTERVAL;
        }
    }
}

struct Bid {
    /// Position of the campaign.
    flight: usize,
    cents: u32,
}

/// The position of the winner and the CPM it pays, or `None` without bids.
fn run_auction(bids: &[Bid], floor_cents: u32) -> Option<(usize, u32)> {
    let mut best: Option<&Bid> = None;
    let mut runner_up_cents = 0;
    for bid in bids {
        match best {
            // Bids come in id order, so the lower id keeps a tie.
            Some(leader) if bid.cents <= leader.cents => runner_up_cents = runner_up_cents.max(bid.cents),
            _ => {
                runner_up_cents = best.map_or(0, |leader| leader.cents);
                best = Some(bid);
            }
        }
    }
    best.map(|bid| (bid.flight, bid.cents.min(floor_cents.max(runner_up_cents + 1))))
}

struct AdServer<'a> {
    flights: Vec<Flight<'a>>,
    index: TargetingIndex,
    pacer: Pacer,
    histories: Vec<ScreenHistory<'a>>,
}

impl<'a> AdServer<'a> {
    fn new(campaigns: &'a [Campaign], screens: usize, weekday: u32, seed: u32) -> Self {
        Self {
            flights: campaigns.iter().map(Flight::new).collect(),
            index: TargetingIndex::new(campaigns, weekday),
            pacer: Pacer { rng: Rng::new(seed), next_review: PACING_INTERVAL },
            histories: (0..screens).map(|_| ScreenHistory::default()).collect(),
        }
    }

    /// Sells one slot. Requests must arrive in order of time.
    fn serve(&mut self, request: &Request<'a>) -> Option<Play<'a>> {
        let &Request { second, hour, screen, audience } = request;
        let history = &mut self.histories[screen.id as usize - 1];
        self.pacer.review(second, &mut self.flights);

        let mut bids = Vec::new();
        for &position in self.index.find(screen) {
            let flight = &mut self.flights[position];
            let cents = flight.campaign.bid_at(hour);
            match find_rejection(flight, cents, request, history, &mut self.pacer) {
                None => bids.push(Bid { flight: position, cents }),
                Some(reason) => flight.rejections[reason as usize] += 1,
            }
        }
        let (winner, price_cents) = run_auction(&bids, screen.floor_cents)?;

        let flight = &mut self.flights[winner];
        let campaign = flight.campaign;
        let play = Play { hour, screen, campaign, audience, cost: u64::from(price_cents) * u64::from(audience) };
        flight.record(&play);
        history.record(campaign);
        Some(play)
    }
}

fn find_rejection(
    flight: &Flight,
    bid_cents: u32,
    request: &Request,
    history: &ScreenHistory,
    pacer: &mut Pacer,
) -> Option<Rejection> {
    let campaign = flight.campaign;
    let &Request { screen, audience, .. } = request;
    if (screen.blocked_categories >> campaign.category) & 1 == 1 {
        Some(Rejection::Blocked)
    } else if !campaign.rule.matches(request) {
        Some(Rejection::Targeting)
    } else if bid_cents < screen.floor_cents {
        Some(Rejection::Floor)
    } else if !flight.can_afford(u64::from(bid_cents) * u64::from(audience)) {
        Some(Rejection::Budget)
    } else if !pacer.admits(flight) {
        Some(Rejection::Pacing)
    } else if history.plays_of(campaign) >= campaign.cap_per_screen {
        Some(Rejection::Frequency)
    } else if !history.is_separate(campaign) {
        Some(Rejection::Separation)
    } else {
        None
    }
}

#[derive(Default)]
struct HourLine {
    requests: u32,
    plays: u32,
}

#[derive(Default)]
struct CountryLine {
    plays: u32,
    audience: u32,
    spent: u64,
}

#[derive(Default)]
struct AdvertiserLine {
    plays: u32,
    spent: u64,
    screens: HashSet<u32>,
}

struct Report<'a> {
    closed: u32,
    unsold: u32,
    hours: Vec<HourLine>,
    countries: Vec<(&'a str, CountryLine)>,
    advertisers: Vec<(u32, AdvertiserLine)>,
    flights: Vec<Flight<'a>>,
}

fn simulate_day<'a>(sites: &'a [Site], campaigns: &'a [Campaign], day: u32) -> Report<'a> {
    let weekday = day % 7;
    let mut rng = Rng::new(day);
    let mut server = AdServer::new(campaigns, sites.len(), weekday, day + 1000);
    let mut hours: Vec<HourLine> = (0..24).map(|_| HourLine::default()).collect();
    let mut log = Vec::new();
    let mut closed = 0;
    for n in 0..REQUESTS_PER_DAY {
        let second = (u64::from(n) * u64::from(SECONDS_PER_DAY) / u64::from(REQUESTS_PER_DAY)) as u32;
        let hour = second / 3600;
        let Site { screen, hourly } = &sites[rng.below(sites.len() as u32) as usize];
        if hour < screen.open_hour || hour >= screen.close_hour {
            closed += 1;
            continue;
        }
        hours[hour as usize].requests += 1;
        let audience = 1 + hourly[(weekday * 24 + hour) as usize] as u32 / 60;
        log.extend(server.serve(&Request { second, hour, screen, audience }));
    }
    summarise(&log, server.flights, hours, closed)
}

fn summarise<'a>(log: &[Play<'a>], mut flights: Vec<Flight<'a>>, mut hours: Vec<HourLine>, closed: u32) -> Report<'a> {
    let mut countries: HashMap<&str, CountryLine> = HashMap::new();
    let mut advertisers: HashMap<u32, AdvertiserLine> = HashMap::new();
    for play in log {
        hours[play.hour as usize].plays += 1;

        let country = countries.entry(&play.screen.country).or_default();
        country.plays += 1;
        country.audience += play.audience;
        country.spent += play.cost;

        let advertiser = advertisers.entry(play.campaign.advertiser).or_default();
        advertiser.plays += 1;
        advertiser.spent += play.cost;
        advertiser.screens.insert(play.screen.id);
    }
    let mut countries: Vec<_> = countries.into_iter().collect();
    countries.sort_unstable_by_key(|&(country, _)| country);
    let mut advertisers: Vec<_> = advertisers.into_iter().collect();
    advertisers.sort_unstable_by_key(|(advertiser, line)| (Reverse(line.spent), *advertiser));
    flights.sort_unstable_by_key(|flight| (Reverse(flight.spent), flight.campaign.id));
    Report { closed, unsold: REQUESTS_PER_DAY - closed - log.len() as u32, hours, countries, advertisers, flights }
}

fn ratio(part: u64, whole: u64) -> f64 {
    if whole == 0 { 0.0 } else { part as f64 / whole as f64 }
}

impl Report<'_> {
    fn hash(&self, hash: &mut Hash) {
        hash.add(self.closed);
        hash.add(self.unsold);
        for &HourLine { requests, plays } in &self.hours {
            hash.add(requests);
            hash.add(plays);
            hash.add_float(ratio(plays.into(), requests.into()));
        }
        for (country, line) in &self.countries {
            hash.add_string(country);
            hash.add(line.plays);
            hash.add(line.audience);
            hash.add(line.spent as u32);
        }
        for (advertiser, line) in &self.advertisers {
            hash.add(*advertiser);
            hash.add(line.plays);
            hash.add(line.spent as u32);
            hash.add(line.screens.len() as u32);
        }
        for flight in &self.flights {
            hash.add(flight.campaign.id);
            hash.add(flight.plays);
            hash.add(flight.audience);
            hash.add(flight.spent as u32);
            hash.add_float(ratio(flight.spent, flight.campaign.budget));
            hash.add_float(ratio(flight.spent, flight.audience.into()));
            for &count in &flight.rejections {
                hash.add(count);
            }
        }
    }
}

fn main() {
    let sites: Vec<Site> = make_pool(2_000, 5)
        .into_iter()
        .map(|screen| {
            let hourly = hourly_impressions(&screen);
            Site { screen, hourly }
        })
        .collect();
    let mut campaign_rng = Rng::new(5);
    let campaigns: Vec<Campaign> = (1..=500).map(|id| Campaign::draw(&mut campaign_rng, id)).collect();

    run(|i| {
        let mut hash = Hash::default();
        simulate_day(&sites, &campaigns, i).hash(&mut hash);
        hash.value()
    });
}
