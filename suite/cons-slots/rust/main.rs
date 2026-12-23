use lib::pool::make_pool;
use lib::{Hash, Rng, run};

const INSTANCES: u32 = 250;
const NODE_LIMIT: u32 = 2_000;
const ADVERTISERS: usize = 16;
/// The categories used here; few, so that they get in each other's way.
const CATEGORIES: u32 = 12;
const SECONDS: [u32; 6] = [10, 10, 10, 15, 15, 20];
/// A creative may leave this much of its slot unused.
const SLACK_SECONDS: u32 = 5;

struct Creative {
    advertiser: u32,
    category: u32,
    seconds: u32,
    /// Most and least plays in one pass of the loop.
    most: u32,
    least: u32,
}

struct Pin {
    slot: usize,
    creative: usize,
}

/// A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits an integer.
struct Loop {
    slot_seconds: Vec<u32>,
    creatives: Vec<Creative>,
    /// Bit `c` is set if category `c` may not run on this screen.
    blocked_categories: u32,
    /// Pairs of categories that may not share a loop.
    exclusions: Vec<(u32, u32)>,
    pins: Vec<Pin>,
}

#[derive(Clone, Copy, PartialEq)]
enum Outcome {
    Solved,
    Infeasible,
    GaveUp,
}

impl Creative {
    fn fits(&self, slot_seconds: u32) -> bool {
        (self.seconds..=self.seconds + SLACK_SECONDS).contains(&slot_seconds)
    }
}

fn draw_seconds(rng: &mut Rng) -> u32 {
    SECONDS[rng.below(SECONDS.len() as u32) as usize]
}

impl Loop {
    fn draw(rng: &mut Rng, blocked_categories: u32) -> Self {
        let slot_seconds: Vec<u32> = (0..20 + rng.below(9)).map(|_| draw_seconds(rng)).collect();
        let loops_per_hour = 3600 / slot_seconds.iter().sum::<u32>();
        let categories: [u32; ADVERTISERS] = std::array::from_fn(|_| rng.below(CATEGORIES));
        let creatives: Vec<Creative> = (0..24 + rng.below(9))
            .map(|_| {
                let advertiser = rng.below(ADVERTISERS as u32);
                let seconds = draw_seconds(rng);
                let most = (10 + rng.below(30)) / loops_per_hour;
                let guaranteed = rng.below(8).saturating_sub(5);
                let category = categories[advertiser as usize];
                // Nobody guarantees plays that a cap or the screen forbids.
                let least = if (blocked_categories >> category) & 1 == 1 { 0 } else { guaranteed.min(most) };
                Creative { advertiser, category, seconds, most, least }
            })
            .collect();
        let exclusions = (0..2)
            .map(|_| {
                let category = rng.below(CATEGORIES);
                (category, (category + 1 + rng.below(CATEGORIES - 1)) % CATEGORIES)
            })
            .collect();
        let mut pins: Vec<Pin> = Vec::new();
        for _ in 0..rng.below(4) {
            let creative = rng.below(creatives.len() as u32) as usize;
            let slot = rng.below(slot_seconds.len() as u32) as usize;
            if creatives[creative].fits(slot_seconds[slot]) && !pins.iter().any(|pin| pin.slot == slot) {
                pins.push(Pin { slot, creative });
            }
        }
        Self { slot_seconds, creatives, blocked_categories, exclusions, pins }
    }
}

/// The set of creatives that `test` accepts, as bits.
fn set_of(creatives: &[Creative], test: impl Fn(&Creative) -> bool) -> u32 {
    creatives.iter().enumerate().filter(|(_, creative)| test(creative)).fold(0, |set, (c, _)| set | 1 << c)
}

/// Backtracking with forward checking: every open slot keeps the set of creatives that may still go there.
struct Solver<'a> {
    nodes: u32,
    /// Creative in each slot.
    placed: Vec<Option<usize>>,
    creatives: &'a [Creative],
    pins: &'a [Pin],
    domains: Vec<u32>,
    plays: Vec<u32>,
    /// Slots and their domains as they were before each change, to undo it.
    trail: Vec<(usize, u32)>,
    /// For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop.
    same_category: Vec<u32>,
    same_advertiser: Vec<u32>,
    excluded: Vec<u32>,
}

impl<'a> Solver<'a> {
    fn new(l: &'a Loop) -> Self {
        let creatives = &l.creatives;
        let sets = |test: &dyn Fn(&Creative, &Creative) -> bool| -> Vec<u32> {
            creatives.iter().map(|a| set_of(creatives, |b| test(a, b))).collect()
        };
        let may_run = |c: &Creative| c.most > 0 && (l.blocked_categories >> c.category) & 1 == 0;
        Self {
            nodes: 0,
            placed: vec![None; l.slot_seconds.len()],
            creatives,
            pins: &l.pins,
            domains: l.slot_seconds.iter().map(|&s| set_of(creatives, |c| c.fits(s) && may_run(c))).collect(),
            plays: vec![0; creatives.len()],
            trail: Vec::new(),
            same_category: sets(&|a, b| a.category == b.category),
            same_advertiser: sets(&|a, b| a.advertiser == b.advertiser),
            excluded: sets(&|a, b| {
                l.exclusions.contains(&(a.category, b.category)) || l.exclusions.contains(&(b.category, a.category))
            }),
        }
    }

    fn solve(&mut self) -> Outcome {
        for pin in self.pins {
            if (self.domains[pin.slot] >> pin.creative) & 1 == 0 || !self.place(pin.slot, pin.creative) {
                return Outcome::Infeasible;
            }
        }
        if self.meets_minimums() { self.search() } else { Outcome::Infeasible }
    }

    fn search(&mut self) -> Outcome {
        let Some(slot) = self.tightest_slot() else { return Outcome::Solved };
        let domain = self.domains[slot];
        let owed = self.owed_creatives();
        for choices in [domain & owed, domain & !owed] {
            let mut rest = choices;
            while rest != 0 {
                if self.nodes == NODE_LIMIT {
                    return Outcome::GaveUp;
                }
                self.nodes += 1;
                let mark = self.trail.len();
                let creative = rest.trailing_zeros() as usize;
                if self.place(slot, creative) && self.meets_minimums() {
                    let outcome = self.search();
                    if outcome != Outcome::Infeasible {
                        return outcome;
                    }
                }
                self.undo(slot, creative, mark);
                rest &= rest - 1;
            }
        }
        Outcome::Infeasible
    }

    /// The open slot with the fewest candidates; the first of equals.
    fn tightest_slot(&self) -> Option<usize> {
        (0..self.placed.len())
            .filter(|&slot| self.placed[slot].is_none())
            .min_by_key(|&slot| self.domains[slot].count_ones())
    }

    fn owed_creatives(&self) -> u32 {
        let owed = |c: &usize| self.plays[*c] < self.creatives[*c].least;
        (0..self.creatives.len()).filter(owed).fold(0, |set, c| set | 1 << c)
    }

    /// Fills a slot and narrows the open ones; false if one of them has no candidate left.
    fn place(&mut self, slot: usize, c: usize) -> bool {
        let size = self.placed.len();
        self.placed[slot] = Some(c);
        self.plays[c] += 1;
        let used_up = if self.plays[c] == self.creatives[c].most { 1 << c } else { 0 };
        for other in 0..size {
            if self.placed[other].is_some() {
                continue;
            }
            let apart = slot.abs_diff(other);
            let distance = apart.min(size - apart);
            let mut barred = used_up | self.excluded[c];
            if distance == 1 {
                barred |= self.same_category[c];
            }
            if distance <= 2 {
                barred |= self.same_advertiser[c];
            }
            let domain = self.domains[other];
            if domain & barred == 0 {
                continue;
            }
            self.trail.push((other, domain));
            self.domains[other] = domain & !barred;
            if self.domains[other] == 0 {
                return false;
            }
        }
        true
    }

    fn undo(&mut self, slot: usize, creative: usize, mark: usize) {
        for (other, domain) in self.trail.drain(mark..).rev() {
            self.domains[other] = domain;
        }
        self.plays[creative] -= 1;
        self.placed[slot] = None;
    }

    /// Whether the open slots still have room for every play that is owed.
    fn meets_minimums(&self) -> bool {
        let open = self.placed.iter().filter(|creative| creative.is_none()).count() as u32;
        let mut total_owed = 0;
        for (c, creative) in self.creatives.iter().enumerate() {
            if self.plays[c] >= creative.least {
                continue;
            }
            let owed = creative.least - self.plays[c];
            total_owed += owed;
            let open_domains = self.domains.iter().zip(&self.placed).filter(|(_, placed)| placed.is_none());
            let candidates: u32 = open_domains.map(|(domain, _)| (domain >> c) & 1).sum();
            if candidates < owed {
                return false;
            }
        }
        total_owed <= open
    }
}

fn main() {
    let pool = make_pool(2_000, 5);

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..INSTANCES {
            let screen = &pool[rng.below(pool.len() as u32) as usize];
            let l = Loop::draw(&mut rng, screen.blocked_categories);
            let mut solver = Solver::new(&l);
            let outcome = solver.solve();
            hash.add(outcome as u32);
            hash.add(solver.nodes);
            if outcome == Outcome::Solved {
                for creative in solver.placed.iter().flatten() {
                    hash.add(*creative as u32);
                }
            }
        }
        hash.value()
    });
}
