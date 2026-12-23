use lib::math::{exp, ln};
use lib::pool::{COUNTRIES, Screen, VENUES, make_pool};
use lib::{Hash, Rng, run};

const CAMPAIGNS: usize = 30;
const CATEGORIES: usize = 6;
const MARKETS: usize = 12;
const KINDS: usize = 4;
const GROUPS: usize = MARKETS * KINDS;
const CENTS_PER_UNIT: f64 = 10_000.0;
/// How often each person sees the network in a week.
const FREQUENCY: f64 = 20.0;

/// What people outside its home markets are worth to a campaign, against 1 at home.
const ABROAD: f64 = 0.25;

const CROWDING: f64 = 0.5;
const CONCENTRATION: f64 = 0.2;
const MISSING: f64 = 6.0;

const MOVES: u32 = 320_000;
const HOTTEST: f64 = 30.0;
const COLDEST: f64 = 0.05;
/// `exp` of less than this is as good as never.
const HOPELESS: f64 = -30.0;

struct Group {
    market: usize,
    people: f64,
    impressions_per_unit: f64,
    /// Units that all campaigns can spend before they get in each other's way.
    comfortable: i32,
    /// Most units per category.
    category_cap: i32,
}

struct Campaign {
    category: usize,
    budget: i32,
    /// Units it can spend in one market without a penalty.
    market_limit: i32,
    /// Value of a thousand people, by group.
    values: [f64; GROUPS],
    /// Least units, by market.
    minimums: [i32; MARKETS],
}

#[derive(Clone, Copy, Default)]
struct Total {
    screens: u64,
    audience: u64,
    floors: u64,
}

fn index_of(names: &[&str], name: &str) -> usize {
    names.iter().position(|&n| n == name).expect("the pool uses only known names")
}

fn make_groups(pool: &[Screen]) -> Vec<Group> {
    let mut totals = [Total::default(); GROUPS];
    for screen in pool {
        let kind = index_of(&VENUES, &screen.venue) % KINDS;
        let total = &mut totals[index_of(&COUNTRIES, &screen.country) * KINDS + kind];
        total.screens += 1;
        total.audience += u64::from(screen.weekly_impressions);
        total.floors += u64::from(screen.floor_cents);
    }
    let make_group = |(g, total): (usize, &Total)| {
        let price = total.floors / total.screens;
        let sellable_cents = (total.audience * price) as f64 / 1000.0;
        Group {
            market: g / KINDS,
            people: total.audience as f64 / FREQUENCY,
            impressions_per_unit: CENTS_PER_UNIT / price as f64 * 1000.0,
            comfortable: (sellable_cents / 4.0 / CENTS_PER_UNIT) as i32,
            category_cap: (sellable_cents * 12.0 / 100.0 / CENTS_PER_UNIT) as i32,
        }
    };
    totals.iter().enumerate().map(make_group).collect()
}

impl Campaign {
    fn draw(rng: &mut Rng) -> Self {
        let category = rng.below(CATEGORIES as u32) as usize;
        let budget = 40 + rng.below(120) as i32;
        let kind_values: [f64; KINDS] = std::array::from_fn(|_| 0.5 + rng.float());
        let market_values: [f64; MARKETS] = std::array::from_fn(|_| if rng.below(3) == 0 { 1.0 } else { ABROAD });
        let values = std::array::from_fn(|g| kind_values[g % KINDS] * market_values[g / KINDS]);
        let mut minimums = [0; MARKETS];
        for _ in 0..3 {
            let market = rng.below(MARKETS as u32) as usize;
            minimums[market] = budget * (5 + rng.below(10) as i32) / 100;
        }
        Self { category, budget, market_limit: budget / 4, values, minimums }
    }

    fn market_penalty(&self, market: usize, units: i32) -> f64 {
        let excess = f64::from((units - self.market_limit).max(0));
        let missing = f64::from((self.minimums[market] - units).max(0));
        CONCENTRATION * excess * excess + MISSING * missing
    }
}

impl Group {
    fn crowding(&self, units: i32) -> f64 {
        let excess = f64::from((units - self.comfortable).max(0));
        CROWDING * excess * excess
    }
}

fn value_of(value_per_thousand: f64, group: &Group, units: i32) -> f64 {
    let reached = group.people * (1.0 - exp(-(f64::from(units) * group.impressions_per_unit) / group.people));
    value_per_thousand * reached / 1000.0
}

/// Units per campaign and group, with the totals that the limits and penalties need.
struct Plan<'a> {
    campaigns: &'a [Campaign],
    groups: &'a [Group],
    units: [[i32; GROUPS]; CAMPAIGNS],
    spent: [i32; CAMPAIGNS],
    by_group: [i32; GROUPS],
    by_category: [[i32; GROUPS]; CATEGORIES],
    by_market: [[i32; MARKETS]; CAMPAIGNS],
}

impl<'a> Plan<'a> {
    fn new(campaigns: &'a [Campaign], groups: &'a [Group]) -> Self {
        Self {
            campaigns,
            groups,
            units: [[0; GROUPS]; CAMPAIGNS],
            spent: [0; CAMPAIGNS],
            by_group: [0; GROUPS],
            by_category: [[0; GROUPS]; CATEGORIES],
            by_market: [[0; MARKETS]; CAMPAIGNS],
        }
    }

    fn budget_left(&self, c: usize) -> i32 {
        self.campaigns[c].budget - self.spent[c]
    }

    fn room_in_category(&self, c: usize, g: usize) -> i32 {
        self.groups[g].category_cap - self.by_category[self.campaigns[c].category][g]
    }

    /// Units beyond the campaign's minimum in the market; negative if some are missing.
    fn surplus(&self, c: usize, market: usize) -> i32 {
        self.by_market[c][market] - self.campaigns[c].minimums[market]
    }

    /// What the score would gain from `delta` more units.
    fn gain(&self, c: usize, g: usize, delta: i32) -> f64 {
        let (campaign, group) = (&self.campaigns[c], &self.groups[g]);
        let value = campaign.values[g];
        let units = self.units[c][g];
        let in_group = self.by_group[g];
        let in_market = self.by_market[c][group.market];
        value_of(value, group, units + delta)
            - value_of(value, group, units)
            - (group.crowding(in_group + delta) - group.crowding(in_group))
            - (campaign.market_penalty(group.market, in_market + delta)
                - campaign.market_penalty(group.market, in_market))
    }

    fn add(&mut self, c: usize, g: usize, delta: i32) {
        self.units[c][g] += delta;
        self.spent[c] += delta;
        self.by_group[g] += delta;
        self.by_category[self.campaigns[c].category][g] += delta;
        self.by_market[c][self.groups[g].market] += delta;
    }

    fn score(&self) -> f64 {
        let mut score = 0.0;
        for (c, campaign) in self.campaigns.iter().enumerate() {
            for (g, group) in self.groups.iter().enumerate() {
                score += value_of(campaign.values[g], group, self.units[c][g]);
            }
            for (market, &units) in self.by_market[c].iter().enumerate() {
                score -= campaign.market_penalty(market, units);
            }
        }
        for (group, &units) in self.groups.iter().zip(&self.by_group) {
            score -= group.crowding(units);
        }
        score
    }

    /// The group among those allowed where `delta` more units gain most.
    fn best_group(&self, c: usize, delta: i32, is_allowed: impl Fn(usize) -> bool) -> Option<usize> {
        let mut best: Option<(usize, f64)> = None;
        for g in (0..GROUPS).filter(|&g| is_allowed(g)) {
            let gain = self.gain(c, g, delta);
            if best.is_none_or(|(_, best_gain)| gain > best_gain) {
                best = Some((g, gain));
            }
        }
        best.map(|(g, _)| g)
    }

    /// Returns the score reached and the number of moves kept.
    fn anneal(&mut self, rng: &mut Rng) -> (f64, u32) {
        let cooling = exp(ln(COLDEST / HOTTEST) / f64::from(MOVES));
        let mut score = self.score();
        let mut kept = 0;
        let mut temperature = HOTTEST;
        for _ in 0..MOVES {
            temperature *= cooling;
            let c = rng.below(CAMPAIGNS as u32) as usize;
            let a = rng.below(GROUPS as u32) as usize;
            let b = rng.below(GROUPS as u32) as usize;
            let units = 1 + rng.below(4) as i32;
            let kind = rng.below(4);
            let (takes, adds) = (kind != 1, kind != 0);
            if takes && self.units[c][a] < units || adds && self.room_in_category(c, b) < units {
                continue;
            }
            if takes && adds && a == b || !takes && self.budget_left(c) < units {
                continue;
            }

            let mut change = 0.0;
            if takes {
                change += self.gain(c, a, -units);
                self.add(c, a, -units);
            }
            if adds {
                change += self.gain(c, b, units);
                self.add(c, b, units);
            }
            if change >= 0.0 || change / temperature > HOPELESS && rng.float() < exp(change / temperature) {
                score += change;
                kept += 1;
                continue;
            }
            if takes {
                self.add(c, a, units);
            }
            if adds {
                self.add(c, b, -units);
            }
        }
        (score, kept)
    }

    /// Moves single units until every campaign has its minimums, or cannot; returns how many it moved.
    fn repair(&mut self) -> u32 {
        let mut moved = 0;
        for c in 0..CAMPAIGNS {
            for market in 0..MARKETS {
                while self.surplus(c, market) < 0 && self.move_into(c, market).is_some() {
                    moved += 1;
                }
            }
        }
        moved
    }

    /// Gives the campaign one more unit in the market; `None` if there is no room or nothing to spare.
    fn move_into(&mut self, c: usize, market: usize) -> Option<()> {
        let to = self.best_group(c, 1, |g| self.groups[g].market == market && self.room_in_category(c, g) > 0)?;
        if self.budget_left(c) == 0 {
            let from = self.best_group(c, -1, |g| {
                let other = self.groups[g].market;
                other != market && self.units[c][g] > 0 && self.surplus(c, other) > 0
            })?;
            self.add(c, from, -1);
        }
        self.add(c, to, 1);
        Some(())
    }
}

fn main() {
    let groups = make_groups(&make_pool(1_000, 7));

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        let campaigns: Vec<Campaign> = (0..CAMPAIGNS).map(|_| Campaign::draw(&mut rng)).collect();
        let mut plan = Plan::new(&campaigns, &groups);
        let (score, kept) = plan.anneal(&mut rng);
        let moved = plan.repair();
        let mut missing = 0;
        for c in 0..CAMPAIGNS {
            for market in 0..MARKETS {
                missing += (-plan.surplus(c, market)).max(0);
            }
        }
        for &units in plan.units.iter().flatten() {
            hash.add(units as u32);
        }
        hash.add_float(score);
        hash.add_float(plan.score());
        for n in [kept, moved, missing as u32] {
            hash.add(n);
        }
        hash.value()
    });
}
