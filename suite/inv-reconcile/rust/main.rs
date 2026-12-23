use std::collections::HashMap;

use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: u32 = 250;
const CREATIVES: u32 = 2000;
const CREATIVES_PER_CAMPAIGN: u32 = 10;
const ROTATION: usize = 12;
const SECONDS: [i32; 4] = [10, 15, 20, 30];

/// How far a play may be from its booking, in seconds.
const TOLERANCE: i32 = 90;
const LATEST: i32 = 1800;

struct Booking {
    id: u32,
    screen: String,
    creative: u32,
    at: i32,
    price_cents: u32,
}

struct Proof {
    id: u32,
    screen: String,
    creative: u32,
    at: i32,
    received_at: i32,
}

#[derive(Default)]
struct Day<'a> {
    bookings: Vec<&'a Booking>,
    proofs: Vec<&'a Proof>,
}

#[derive(Default)]
struct ScreenReport<'a> {
    matched: u32,
    late: u32,
    billed_cents: u32,
    /// Sum over the matched plays.
    drift: i32,
    missing: Vec<&'a Booking>,
    extra: Vec<&'a Proof>,
}

#[derive(Default)]
struct CampaignReport {
    matched: u32,
    late: u32,
    missing: u32,
    booked_cents: u32,
    billed_cents: u32,
}

// --- Matching

fn group_by_screen<'a>(bookings: &'a [Booking], proofs: &'a [Proof], as_of: i32) -> HashMap<&'a str, Day<'a>> {
    let mut days: HashMap<&str, Day> = HashMap::new();
    for booking in bookings.iter().take_while(|b| b.at <= as_of) {
        days.entry(&booking.screen).or_default().bookings.push(booking);
    }
    for proof in proofs.iter().take_while(|p| p.received_at <= as_of) {
        days.entry(&proof.screen).or_default().proofs.push(proof);
    }
    for day in days.values_mut() {
        day.proofs.sort_unstable_by_key(|p| (p.at, p.id));
    }
    days
}

/// The proof each booking claims, and which proofs are taken.
struct Claims<'a> {
    day: &'a Day<'a>,
    proofs: Vec<Option<&'a Proof>>,
    taken: Vec<bool>,
}

impl<'a> Claims<'a> {
    fn new(day: &'a Day<'a>) -> Self {
        Self { day, proofs: vec![None; day.bookings.len()], taken: vec![false; day.proofs.len()] }
    }

    /// Every booking still without a proof takes the first free one played `least` to `most` seconds after its time.
    fn claim(&mut self, least: i32, most: i32) {
        let proofs = &self.day.proofs;
        let mut from = 0;
        for (booking, claimed) in self.day.bookings.iter().zip(&mut self.proofs) {
            while from < proofs.len() && proofs[from].at < booking.at + least {
                from += 1;
            }
            if claimed.is_some() {
                continue;
            }
            for (proof, taken) in proofs[from..].iter().zip(&mut self.taken[from..]) {
                if proof.at > booking.at + most {
                    break;
                }
                if !*taken && proof.creative == booking.creative {
                    *taken = true;
                    *claimed = Some(proof);
                    break;
                }
            }
        }
    }
}

fn reconcile<'a>(day: &'a Day<'a>, campaigns: &mut HashMap<u32, CampaignReport>) -> ScreenReport<'a> {
    let mut claims = Claims::new(day);
    claims.claim(-TOLERANCE, TOLERANCE);
    claims.claim(TOLERANCE + 1, LATEST);

    let extra = day.proofs.iter().zip(&claims.taken).filter(|&(_, taken)| !taken).map(|(&proof, _)| proof).collect();
    let mut report = ScreenReport { extra, ..ScreenReport::default() };
    for (&booking, claimed) in day.bookings.iter().zip(&claims.proofs) {
        let campaign = campaigns.entry(booking.creative / CREATIVES_PER_CAMPAIGN).or_default();
        campaign.booked_cents += booking.price_cents;
        let Some(proof) = claimed else {
            campaign.missing += 1;
            report.missing.push(booking);
            continue;
        };
        let drift = proof.at - booking.at;
        let mut billed = booking.price_cents;
        if drift > TOLERANCE {
            billed /= 2;
            campaign.late += 1;
            report.late += 1;
        } else {
            campaign.matched += 1;
            report.matched += 1;
            report.drift += drift;
        }
        campaign.billed_cents += billed;
        report.billed_cents += billed;
    }
    report
}

// --- Setup

struct Player {
    clock_error: i32,
    sends_batches: bool,
    rotation: [u32; ROTATION],
}

impl Player {
    fn draw(rng: &mut Rng) -> Self {
        let clock_error = if rng.below(10) == 0 { rng.below(121) as i32 - 60 } else { 0 };
        let sends_batches = rng.below(20) == 0;
        Self { clock_error, sends_batches, rotation: std::array::from_fn(|_| rng.below(CREATIVES)) }
    }

    fn pick(&self, rng: &mut Rng) -> u32 {
        self.rotation[rng.below(ROTATION as u32) as usize]
    }
}

/// When a booking for `at` really plays, if it does.
fn draw_play(rng: &mut Rng, at: i32) -> Option<i32> {
    match rng.below(100) {
        0..4 => None,
        4..9 => Some(at + TOLERANCE + 1 + rng.below(2700) as i32),
        _ => Some(at + rng.below(61) as i32 - 20),
    }
}

struct Simulation {
    rng: Rng,
    bookings: Vec<Booking>,
    proofs: Vec<Proof>,
}

impl Simulation {
    fn prove(&mut self, screen: &Screen, player: &Player, creative: u32, played_at: i32) {
        let received_at = played_at + self.rng.below(if player.sends_batches { 14_400 } else { 120 }) as i32;
        self.proofs.push(Proof {
            id: self.proofs.len() as u32 + 1,
            screen: screen.code.clone(),
            creative,
            at: played_at + player.clock_error,
            received_at,
        });
    }

    fn run(&mut self, screen: &Screen) {
        let player = Player::draw(&mut self.rng);
        let mut at = (screen.open_hour * 3600 + self.rng.below(30)) as i32;
        while at < (screen.close_hour * 3600) as i32 {
            let creative = player.pick(&mut self.rng);
            let seconds = SECONDS[self.rng.below(SECONDS.len() as u32) as usize];
            self.bookings.push(Booking {
                id: self.bookings.len() as u32 + 1,
                screen: screen.code.clone(),
                creative,
                at,
                price_cents: 20 + self.rng.below(180),
            });
            if let Some(played_at) = draw_play(&mut self.rng, at) {
                self.prove(screen, &player, creative, played_at);
                if self.rng.below(100) == 0 {
                    self.prove(screen, &player, creative, played_at);
                }
            }
            if self.rng.below(60) == 0 {
                let unbooked = player.pick(&mut self.rng);
                let played_at = at + self.rng.below(60) as i32;
                self.prove(screen, &player, unbooked, played_at);
            }
            at += seconds + self.rng.below(60) as i32;
        }
    }
}

fn main() {
    let mut simulation = Simulation { rng: Rng::new(77), bookings: Vec::new(), proofs: Vec::new() };
    for screen in &make_pool(SCREENS, 12) {
        simulation.run(screen);
    }
    let Simulation { mut bookings, mut proofs, .. } = simulation;
    bookings.sort_unstable_by_key(|b| (b.at, b.id));
    proofs.sort_unstable_by_key(|p| (p.received_at, p.id));

    run(|i| {
        let as_of = 36_000 + Rng::new(i).below(57_600) as i32;
        let mut days: Vec<(&str, Day)> = group_by_screen(&bookings, &proofs, as_of).into_iter().collect();
        days.sort_unstable_by_key(|&(code, _)| code);
        let mut campaigns = HashMap::new();
        let mut hash = Hash::default();
        for (code, day) in &days {
            let report = reconcile(day, &mut campaigns);
            hash.add_string(code);
            let (missing, extra) = (report.missing.len() as u32, report.extra.len() as u32);
            for n in [report.matched, report.late, missing, extra, report.billed_cents] {
                hash.add(n);
            }
            hash.add_float(if report.matched == 0 { 0.0 } else { f64::from(report.drift) / f64::from(report.matched) });
            for booking in &report.missing {
                hash.add(booking.id);
            }
            for proof in &report.extra {
                hash.add(proof.id);
            }
        }
        let mut campaigns: Vec<(u32, CampaignReport)> = campaigns.into_iter().collect();
        campaigns.sort_unstable_by_key(|&(id, _)| id);
        for (id, c) in &campaigns {
            for n in [*id, c.matched, c.late, c.missing, c.booked_cents, c.billed_cents] {
                hash.add(n);
            }
        }
        hash.value()
    });
}
