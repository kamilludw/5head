use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};

use lib::pool::{COUNTRIES, Screen, VENUES, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const DAYPART_STARTS: [usize; 5] = [0, 6, 10, 16, 20];
const CAMPAIGNS: u32 = 60;
/// Impressions are allocated in blocks of this many.
const BLOCK: i32 = 1000;

/// A screen in one daypart, with the blocks a week holds.
struct Slot<'a> {
    screen: &'a Screen,
    daypart: usize,
    capacity: u32,
}

struct Campaign {
    id: u32,
    goal: u32,
    countries: HashSet<&'static str>,
    /// What a block on each targeted venue costs on top of the screen's own price.
    venue_penalties: HashMap<&'static str, u32>,
    /// Bit `d` is set if daypart `d` is targeted.
    dayparts: u32,
    category: u32,
}

struct Row<'a> {
    slot: &'a Slot<'a>,
    blocks: u32,
}

struct Allocation<'a> {
    campaign: &'a Campaign,
    delivered: u32,
    shortfall: u32,
    cost: u32,
    rows: Vec<Row<'a>>,
}

struct Edge {
    to: usize,
    residual: u32,
    cost: i32,
}

/// Edges are stored in pairs: edge `e ^ 1` is the reverse of edge `e` and holds its flow.
struct FlowNetwork {
    edges: Vec<Edge>,
    adjacency: Vec<Vec<usize>>,
    potentials: Vec<i32>,
    levels: Vec<Option<u32>>,
    /// Per node, the first edge that the current blocking flow has not used up.
    next_edge: Vec<usize>,
}

impl FlowNetwork {
    fn new(nodes: usize) -> Self {
        Self {
            edges: Vec::new(),
            adjacency: vec![Vec::new(); nodes],
            potentials: vec![0; nodes],
            levels: Vec::new(),
            next_edge: Vec::new(),
        }
    }

    fn add_edge(&mut self, from: usize, to: usize, capacity: u32, cost: i32) -> usize {
        let id = self.edges.len();
        self.edges.push(Edge { to, residual: capacity, cost });
        self.edges.push(Edge { to: from, residual: 0, cost: -cost });
        self.adjacency[from].push(id);
        self.adjacency[to].push(id + 1);
        id
    }

    fn flow_of(&self, edge: usize) -> u32 {
        self.edges[edge ^ 1].residual
    }

    /// Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative.
    fn min_cost_max_flow(&mut self, source: usize, sink: usize) -> (u32, u32) {
        let mut flow = 0;
        let mut cost = 0;
        while self.raise_potentials(source, sink) {
            let mut pushed = 0;
            while self.assign_levels(source, sink) {
                self.next_edge = vec![0; self.adjacency.len()];
                pushed += self.push(source, sink, u32::MAX);
            }
            flow += pushed;
            cost += pushed * (self.potentials[sink] - self.potentials[source]) as u32;
        }
        (flow, cost)
    }

    fn reduced_cost(&self, from: usize, edge: &Edge) -> i32 {
        edge.cost + self.potentials[from] - self.potentials[edge.to]
    }

    /// Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach.
    fn raise_potentials(&mut self, source: usize, sink: usize) -> bool {
        let mut distances = vec![i32::MAX; self.adjacency.len()];
        distances[source] = 0;
        let mut buckets = vec![vec![source]];
        let mut distance = 0;
        while (distance as usize) < buckets.len() && distance < distances[sink] {
            // The bucket grows during the loop when an edge is free.
            let mut i = 0;
            while let Some(&node) = buckets[distance as usize].get(i) {
                i += 1;
                if distances[node] != distance {
                    continue;
                }
                for &id in &self.adjacency[node] {
                    let edge = &self.edges[id];
                    if edge.residual == 0 {
                        continue;
                    }
                    let next = distance + self.reduced_cost(node, edge);
                    if next >= distances[edge.to] {
                        continue;
                    }
                    distances[edge.to] = next;
                    if buckets.len() <= next as usize {
                        buckets.resize(next as usize + 1, Vec::new());
                    }
                    buckets[next as usize].push(edge.to);
                }
            }
            distance += 1;
        }
        let limit = distances[sink];
        if limit == i32::MAX {
            return false;
        }
        for (potential, distance) in self.potentials.iter_mut().zip(distances) {
            *potential += distance.min(limit);
        }
        true
    }

    /// Numbers the nodes by steps from the source over free edges. False if none lead to the sink.
    fn assign_levels(&mut self, source: usize, sink: usize) -> bool {
        self.levels = vec![None; self.adjacency.len()];
        self.levels[source] = Some(0);
        let mut queue = vec![(source, 0)];
        let mut i = 0;
        while let Some(&(node, level)) = queue.get(i) {
            i += 1;
            for &id in &self.adjacency[node] {
                let edge = &self.edges[id];
                if edge.residual == 0 || self.levels[edge.to].is_some() || self.reduced_cost(node, edge) != 0 {
                    continue;
                }
                self.levels[edge.to] = Some(level + 1);
                queue.push((edge.to, level + 1));
            }
        }
        self.levels[sink].is_some()
    }

    /// Sends up to `limit` from `node` to the sink along free edges, one level at a time.
    fn push(&mut self, node: usize, sink: usize, limit: u32) -> u32 {
        if node == sink {
            return limit;
        }
        let next_level = self.levels[node].map(|level| level + 1);
        let mut pushed = 0;
        while let Some(&id) = self.adjacency[node].get(self.next_edge[node]) {
            let edge = &self.edges[id];
            if edge.residual > 0 && self.levels[edge.to] == next_level && self.reduced_cost(node, edge) == 0 {
                let amount = self.push(edge.to, sink, edge.residual.min(limit - pushed));
                self.edges[id].residual -= amount;
                self.edges[id ^ 1].residual += amount;
                pushed += amount;
                if pushed == limit {
                    break;
                }
            }
            self.next_edge[node] += 1;
        }
        pushed
    }
}

fn make_slots(pool: &[Screen]) -> Vec<Slot<'_>> {
    pool.iter()
        .flat_map(|screen| {
            let mut impressions = [0; DAYPART_STARTS.len()];
            for (h, expected) in hourly_impressions(screen).into_iter().enumerate() {
                let daypart = DAYPART_STARTS.iter().rposition(|&start| start <= h % 24);
                impressions[daypart.expect("the first daypart starts at 0")] += expected;
            }
            impressions
                .into_iter()
                .enumerate()
                .map(move |(daypart, total)| Slot { screen, daypart, capacity: (total / BLOCK) as u32 })
                .filter(|slot| slot.capacity > 0)
        })
        .collect()
}

impl Campaign {
    fn draw(rng: &mut Rng, id: u32) -> Self {
        // Struct fields are evaluated in the order written, which is the order the other languages draw in.
        Self {
            id,
            goal: 100 + rng.below(900),
            countries: COUNTRIES.into_iter().filter(|_| rng.below(4) == 0).collect(),
            venue_penalties: VENUES
                .into_iter()
                .map(|venue| (venue, rng.below(12)))
                .filter(|&(_, penalty)| penalty < 8)
                .collect(),
            dayparts: 1 + rng.below(31),
            category: rng.below(24),
        }
    }

    /// The cost of a block of this slot, or `None` if the campaign does not target it.
    fn block_cost(&self, &Slot { screen, daypart, .. }: &Slot) -> Option<u32> {
        if (self.dayparts >> daypart) & 1 == 0 || (screen.blocked_categories >> self.category) & 1 == 1 {
            return None;
        }
        if !self.countries.contains(screen.country.as_str()) {
            return None;
        }
        let penalty = self.venue_penalties.get(screen.venue.as_str())?;
        Some(1 + screen.floor_cents / 200 + penalty)
    }
}

struct Offer<'a> {
    slot: &'a Slot<'a>,
    cost: u32,
    edge: usize,
}

fn allocate<'a>(
    campaigns: &'a [Campaign],
    slots: &'a [Slot<'a>],
    free_blocks: &[u32],
) -> (u32, u32, Vec<Allocation<'a>>) {
    let (source, sink, first_campaign) = (0, 1, 2);
    let first_slot = first_campaign + campaigns.len();
    let mut network = FlowNetwork::new(first_slot + slots.len());
    for (s, &free) in free_blocks.iter().enumerate() {
        network.add_edge(first_slot + s, sink, free, 0);
    }
    let mut offers = Vec::with_capacity(campaigns.len());
    for (c, campaign) in campaigns.iter().enumerate() {
        network.add_edge(source, first_campaign + c, campaign.goal, 0);
        let mut eligible = Vec::new();
        for (s, slot) in slots.iter().enumerate() {
            if let Some(cost) = campaign.block_cost(slot) {
                let edge = network.add_edge(first_campaign + c, first_slot + s, campaign.goal, cost as i32);
                eligible.push(Offer { slot, cost, edge });
            }
        }
        offers.push(eligible);
    }

    let (blocks, cost) = network.min_cost_max_flow(source, sink);

    let mut allocations: Vec<Allocation> = campaigns
        .iter()
        .zip(offers)
        .map(|(campaign, offers)| {
            let mut allocation =
                Allocation { campaign, delivered: 0, shortfall: campaign.goal, cost: 0, rows: Vec::new() };
            for Offer { slot, cost, edge } in offers {
                let blocks = network.flow_of(edge);
                if blocks == 0 {
                    continue;
                }
                allocation.delivered += blocks;
                allocation.shortfall -= blocks;
                allocation.cost += blocks * cost;
                allocation.rows.push(Row { slot, blocks });
            }
            allocation.rows.sort_unstable_by_key(|row| (Reverse(row.blocks), row.slot.screen.id, row.slot.daypart));
            allocation
        })
        .collect();
    allocations.sort_unstable_by_key(|a| (Reverse(a.shortfall), a.campaign.id));
    (blocks, cost, allocations)
}

fn main() {
    let pool = make_pool(600, 4);
    let slots = make_slots(&pool);

    run(|i| {
        let mut rng = Rng::new(i);
        let free_blocks: Vec<u32> =
            slots.iter().map(|slot| slot.capacity - slot.capacity * rng.below(60) / 100).collect();
        let campaigns: Vec<Campaign> = (1..=CAMPAIGNS).map(|id| Campaign::draw(&mut rng, id)).collect();
        let (blocks, cost, allocations) = allocate(&campaigns, &slots, &free_blocks);

        let mut hash = Hash::default();
        hash.add(blocks);
        hash.add(cost);
        for allocation in &allocations {
            hash.add(allocation.campaign.id);
            hash.add(allocation.delivered);
            hash.add(allocation.shortfall);
            let screens: HashSet<u32> = allocation.rows.iter().map(|row| row.slot.screen.id).collect();
            hash.add(screens.len() as u32);
            hash.add_float(match allocation.delivered {
                0 => 0.0,
                delivered => f64::from(allocation.cost) / f64::from(delivered),
            });
            for row in &allocation.rows {
                hash.add(row.slot.screen.id);
                hash.add(row.slot.daypart as u32);
                hash.add(row.blocks);
            }
        }
        hash.value()
    });
}
