use std::collections::{HashMap, HashSet, VecDeque};

use lib::{Hash, Rng, run};

const BIDS: u32 = 240_000;
const NOTICES_PER_ITERATION: usize = 200_000;
const CAMPAIGNS: usize = 40;
const REASONS: usize = 4;
const SECONDS: [u32; 4] = [10, 15, 20, 30];

const MINUTE: i32 = 60_000;
const DEDUPE_MS: i32 = 10 * MINUTE;
const JOIN_MS: i32 = 15 * MINUTE;

#[derive(Clone)]
struct Notice {
    id: String,
    bid: String,
    campaign: usize,
    at: i32,
    arrived_at: i32,
    detail: Detail,
}

#[derive(Clone)]
enum Detail {
    Win { price_cents: u32 },
    Loss { reason: usize },
    Play { seconds: u32 },
}

#[derive(Default)]
struct Sums {
    wins: u32,
    spend_cents: u32,
    /// By reason.
    losses: [u32; REASONS],
    plays: u32,
    seconds: u32,
    pairs: u32,
    paired_cents: u32,
    /// From win to play, summed over the pairs.
    delay_ms: i64,
}

type Window = HashMap<usize, Sums>;

// --- The pipeline

struct Pipeline<'a> {
    hash: Hash,
    lateness: i32,

    known: HashSet<&'a str>,
    known_by_arrival: VecDeque<&'a Notice>,
    /// By bid: the half of a pair that came first.
    waiting: HashMap<&'a str, &'a Notice>,
    waiting_by_arrival: VecDeque<&'a Notice>,

    windows: HashMap<i32, Window>,
    /// The minutes before this one are closed.
    first_open: i32,

    duplicates: u32,
    late: u32,
    unplayed: [u32; CAMPAIGNS],
    orphaned: [u32; CAMPAIGNS],
}

impl<'a> Pipeline<'a> {
    fn new(lateness: i32) -> Self {
        Self {
            hash: Hash::default(),
            lateness,
            known: HashSet::new(),
            known_by_arrival: VecDeque::new(),
            waiting: HashMap::new(),
            waiting_by_arrival: VecDeque::new(),
            windows: HashMap::new(),
            first_open: 0,
            duplicates: 0,
            late: 0,
            unplayed: [0; CAMPAIGNS],
            orphaned: [0; CAMPAIGNS],
        }
    }

    fn process(&mut self, notice: &'a Notice) {
        self.forget_ids(notice.arrived_at - DEDUPE_MS);
        self.give_up(notice.arrived_at - JOIN_MS);
        if !self.known.insert(&notice.id) {
            self.duplicates += 1;
            return;
        }
        self.known_by_arrival.push_back(notice);

        let minute = notice.at / MINUTE;
        if minute < self.first_open {
            self.late += 1;
            return;
        }
        self.count(notice, minute);
        self.close_before((notice.at - self.lateness) / MINUTE);
    }

    fn finish(mut self) -> u32 {
        self.close_before(i32::MAX);
        for n in [self.duplicates, self.late, self.known.len() as u32, self.waiting.len() as u32] {
            self.hash.add(n);
        }
        for (unplayed, orphaned) in self.unplayed.into_iter().zip(self.orphaned) {
            self.hash.add(unplayed);
            self.hash.add(orphaned);
        }
        self.hash.value()
    }

    fn forget_ids(&mut self, until: i32) {
        while let Some(first) = self.known_by_arrival.pop_front_if(|first| first.arrived_at <= until) {
            self.known.remove(first.id.as_str());
        }
    }

    fn give_up(&mut self, until: i32) {
        while let Some(first) = self.waiting_by_arrival.pop_front_if(|first| first.arrived_at <= until) {
            // It may have found its other half since.
            if !self.waiting.get(first.bid.as_str()).is_some_and(|held| std::ptr::eq(*held, first)) {
                continue;
            }
            self.waiting.remove(first.bid.as_str());
            match first.detail {
                Detail::Win { .. } => self.unplayed[first.campaign] += 1,
                _ => self.orphaned[first.campaign] += 1,
            }
        }
    }

    fn count(&mut self, notice: &'a Notice, minute: i32) {
        let sums = self.windows.entry(minute).or_default().entry(notice.campaign).or_default();
        match notice.detail {
            Detail::Win { price_cents } => {
                sums.wins += 1;
                sums.spend_cents += price_cents;
            }
            Detail::Loss { reason } => {
                sums.losses[reason] += 1;
                return;
            }
            Detail::Play { seconds } => {
                sums.plays += 1;
                sums.seconds += seconds;
            }
        }
        let pair = self.waiting.get(notice.bid.as_str()).and_then(|other| pair_up(notice, other));
        let Some(Pair { price_cents, delay_ms }) = pair else {
            self.waiting.insert(&notice.bid, notice);
            self.waiting_by_arrival.push_back(notice);
            return;
        };
        self.waiting.remove(notice.bid.as_str());
        sums.pairs += 1;
        sums.paired_cents += price_cents;
        sums.delay_ms += i64::from(delay_ms);
    }

    fn close_before(&mut self, minute: i32) {
        if minute <= self.first_open {
            return;
        }
        self.first_open = minute;
        let mut due: Vec<(i32, Window)> = self.windows.extract_if(|&m, _| m < minute).collect();
        due.sort_unstable_by_key(|&(m, _)| m);
        for (m, window) in due {
            self.hash_window(m, window);
        }
    }

    fn hash_window(&mut self, minute: i32, window: Window) {
        let hash = &mut self.hash;
        hash.add(minute as u32);
        hash.add(window.len() as u32);
        let mut campaigns: Vec<(usize, Sums)> = window.into_iter().collect();
        campaigns.sort_unstable_by_key(|&(campaign, _)| campaign);
        for (campaign, sums) in &campaigns {
            hash.add(*campaign as u32);
            hash.add(sums.wins);
            hash.add(sums.spend_cents);
            for &count in &sums.losses {
                hash.add(count);
            }
            for n in [sums.plays, sums.seconds, sums.pairs, sums.paired_cents] {
                hash.add(n);
            }
            hash.add_int(sums.delay_ms);
        }
    }
}

struct Pair {
    price_cents: u32,
    delay_ms: i32,
}

/// `None` unless one is a win and the other a play.
fn pair_up(a: &Notice, b: &Notice) -> Option<Pair> {
    match (&a.detail, &b.detail) {
        (&Detail::Win { price_cents }, Detail::Play { .. }) => Some(Pair { price_cents, delay_ms: b.at - a.at }),
        (Detail::Play { .. }, &Detail::Win { price_cents }) => Some(Pair { price_cents, delay_ms: a.at - b.at }),
        _ => None,
    }
}

// --- The stream

fn draw_delay(rng: &mut Rng) -> i32 {
    let longest = match rng.below(100) {
        0..80 => 2000,
        80..97 => 60_000,
        _ => 900_000,
    };
    rng.below(longest) as i32
}

struct Sender {
    rng: Rng,
    stream: Vec<Notice>,
}

impl Sender {
    fn send(&mut self, mut notice: Notice) {
        notice.arrived_at = notice.at + draw_delay(&mut self.rng);
        let mut again = None;
        if self.rng.below(20) == 0 {
            let longest = if self.rng.below(10) == 0 { 1_200_000 } else { 60_000 };
            let arrived_at = notice.arrived_at + self.rng.below(longest) as i32;
            again = Some(Notice { arrived_at, ..notice.clone() });
        }
        self.stream.push(notice);
        self.stream.extend(again);
    }
}

fn make_stream() -> Vec<Notice> {
    let mut sender = Sender { rng: Rng::new(63), stream: Vec::new() };
    let mut at = 0;
    for b in 0..BIDS {
        at += sender.rng.below(60) as i32;
        let u = sender.rng.float();
        let campaign = (u * u * CAMPAIGNS as f64) as usize;
        let bid = format!("{:08x}", b.wrapping_mul(0x9e37_79b1));
        let notice = |kind: &str, at: i32, detail: Detail| Notice {
            id: format!("{bid}-{kind}"),
            bid: bid.clone(),
            campaign,
            at,
            arrived_at: 0,
            detail,
        };
        let plays = if sender.rng.below(100) < 35 {
            let price_cents = 100 + sender.rng.below(900);
            sender.send(notice("win", at, Detail::Win { price_cents }));
            sender.rng.below(10) != 0
        } else {
            let reason = sender.rng.below(REASONS as u32) as usize;
            sender.send(notice("loss", at, Detail::Loss { reason }));
            sender.rng.below(200) == 0
        };
        if !plays {
            continue;
        }
        let played_at = at + 1000 + sender.rng.below(240_000) as i32;
        let seconds = SECONDS[sender.rng.below(SECONDS.len() as u32) as usize];
        sender.send(notice("play", played_at, Detail::Play { seconds }));
    }
    let mut stream = sender.stream;
    // Stable, so notices that arrive together keep their order.
    stream.sort_by_key(|notice| notice.arrived_at);
    stream
}

fn main() {
    let stream = make_stream();

    run(|i| {
        let mut rng = Rng::new(i);
        let first = rng.below((stream.len() - NOTICES_PER_ITERATION) as u32) as usize;
        let mut pipeline = Pipeline::new(30_000 + rng.below(90_000) as i32);
        for notice in &stream[first..first + NOTICES_PER_ITERATION] {
            pipeline.process(notice);
        }
        pipeline.finish()
    });
}
