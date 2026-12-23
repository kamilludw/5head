use lib::{Hash, Rng, run};

const SIDE: usize = 200;
const JUNCTIONS: usize = SIDE * SIDE;
const SPACING: usize = 250;
const MAIN_EVERY: usize = 20;
const MAIN_PACE: u32 = 2;

const DEPOTS: usize = 3;
const DESTINATIONS: usize = 50;
const PAIRS: usize = 24;

const UNREACHED: u32 = i32::MAX as u32;

struct Road {
    from: usize,
    to: usize,
    cost: u32,
}

struct Position {
    x: u32,
    y: u32,
}

/// The roads that leave junction `n` are `first_road[n]..first_road[n + 1]`.
struct Network {
    positions: Vec<Position>,
    first_road: Vec<u32>,
    ends: Vec<u32>,
    costs: Vec<u32>,
}

/// The cheapest ways from one junction to all others.
struct Tree {
    source: u32,
    costs: Vec<u32>,
    previous: Vec<u32>,
}

struct Route {
    cost: u32,
    settled: u32,
    path: Vec<u32>,
}

impl Position {
    fn distance_to(&self, other: &Self) -> f64 {
        let dx = f64::from(self.x) - f64::from(other.x);
        let dy = f64::from(self.y) - f64::from(other.y);
        (dx * dx + dy * dy).sqrt()
    }
}

fn draw_roads(rng: &mut Rng, positions: &[Position]) -> Vec<Road> {
    let mut roads = Vec::new();
    let mut connect = |a: usize, b: usize, missing: u32, is_main: bool| {
        let fate = if is_main { missing } else { rng.below(20) };
        if fate < missing {
            return;
        }
        let pace = if is_main { MAIN_PACE } else { 3 + rng.below(4) };
        let cost = positions[a].distance_to(&positions[b]).ceil() as u32 * pace;
        if fate != 19 {
            roads.push(Road { from: a, to: b, cost });
        }
        if fate != 18 {
            roads.push(Road { from: b, to: a, cost });
        }
    };
    for row in 0..SIDE {
        for column in 0..SIDE {
            let node = row * SIDE + column;
            let has_right = column + 1 < SIDE;
            let has_lower = row + 1 < SIDE;
            if has_right {
                connect(node, node + 1, 3, row % MAIN_EVERY == 0);
            }
            if has_lower {
                connect(node, node + SIDE, 3, column % MAIN_EVERY == 0);
            }
            if has_right && has_lower {
                connect(node, node + SIDE + 1, 17, false);
            }
        }
    }
    roads
}

#[derive(Clone, Copy)]
struct Entry {
    priority: u32,
    node: u32,
}

impl Entry {
    fn is_before(self, other: Self) -> bool {
        self.priority < other.priority || (self.priority == other.priority && self.node < other.node)
    }
}

/// A binary heap with the lowest entry on top.
#[derive(Default)]
struct Queue {
    items: Vec<Entry>,
}

impl Queue {
    fn push(&mut self, item: Entry) {
        let mut i = self.items.len();
        self.items.push(item);
        while i > 0 {
            let parent = (i - 1) / 2;
            if !item.is_before(self.items[parent]) {
                break;
            }
            self.items[i] = self.items[parent];
            i = parent;
        }
        self.items[i] = item;
    }

    fn pop(&mut self) -> Option<Entry> {
        let last = self.items.pop()?;
        let Some(&top) = self.items.first() else { return Some(last) };
        self.sift_down(last);
        Some(top)
    }

    /// Puts `item` in the place of the top and lets it sink.
    fn sift_down(&mut self, item: Entry) {
        let items = &mut self.items;
        let mut i = 0;
        loop {
            let mut child = 2 * i + 1;
            if child >= items.len() {
                break;
            }
            if child + 1 < items.len() && items[child + 1].is_before(items[child]) {
                child += 1;
            }
            if !items[child].is_before(item) {
                break;
            }
            items[i] = items[child];
            i = child;
        }
        items[i] = item;
    }
}

impl Network {
    fn new() -> Self {
        let mut rng = Rng::new(1);
        let positions: Vec<Position> = (0..JUNCTIONS)
            .map(|node| {
                let x = (SPACING * (node % SIDE)) as u32 + rng.below(151);
                let y = (SPACING * (node / SIDE)) as u32 + rng.below(151);
                Position { x, y }
            })
            .collect();
        let roads = draw_roads(&mut rng, &positions);

        let mut first_road = vec![0; JUNCTIONS + 1];
        for road in &roads {
            first_road[road.from + 1] += 1;
        }
        for node in 0..JUNCTIONS {
            first_road[node + 1] += first_road[node];
        }
        let mut next = first_road.clone();
        let mut ends = vec![0; roads.len()];
        let mut costs = vec![0; roads.len()];
        for road in &roads {
            let slot = next[road.from] as usize;
            next[road.from] += 1;
            ends[slot] = road.to as u32;
            costs[slot] = road.cost;
        }
        Self { positions, first_road, ends, costs }
    }

    /// The end and the cost of each road that leaves `node`.
    fn roads_from(&self, node: u32) -> impl Iterator<Item = (u32, u32)> {
        let roads = self.first_road[node as usize] as usize..self.first_road[node as usize + 1] as usize;
        self.ends[roads.clone()].iter().copied().zip(self.costs[roads].iter().copied())
    }

    fn dijkstra(&self, source: u32) -> Tree {
        let mut tree = Tree::new(source);
        let mut queue = Queue::default();
        queue.push(Entry { priority: 0, node: source });
        while let Some(Entry { priority: cost, node }) = queue.pop() {
            if cost > tree.costs[node as usize] {
                continue;
            }
            for (end, road_cost) in self.roads_from(node) {
                let through = cost + road_cost;
                if through >= tree.costs[end as usize] {
                    continue;
                }
                tree.costs[end as usize] = through;
                tree.previous[end as usize] = node;
                queue.push(Entry { priority: through, node: end });
            }
        }
        tree
    }

    fn a_star(&self, source: u32, target: u32) -> Route {
        let mut tree = Tree::new(source);
        let mut is_settled = vec![false; JUNCTIONS];
        let goal = &self.positions[target as usize];
        let bound = |node: u32| MAIN_PACE * self.positions[node as usize].distance_to(goal).floor() as u32;
        let mut settled = 0;
        let mut queue = Queue::default();
        queue.push(Entry { priority: bound(source), node: source });
        while let Some(Entry { node, .. }) = queue.pop() {
            if is_settled[node as usize] {
                continue;
            }
            is_settled[node as usize] = true;
            settled += 1;
            if node == target {
                break;
            }
            let cost = tree.costs[node as usize];
            for (end, road_cost) in self.roads_from(node) {
                let through = cost + road_cost;
                if through >= tree.costs[end as usize] {
                    continue;
                }
                tree.costs[end as usize] = through;
                tree.previous[end as usize] = node;
                queue.push(Entry { priority: through + bound(end), node: end });
            }
        }
        Route { cost: tree.costs[target as usize], settled, path: tree.path_to(target) }
    }
}

impl Tree {
    fn new(source: u32) -> Self {
        let mut costs = vec![UNREACHED; JUNCTIONS];
        costs[source as usize] = 0;
        Self { source, costs, previous: vec![0; JUNCTIONS] }
    }

    /// From the source to the target, both included; empty if there is no way.
    fn path_to(&self, target: u32) -> Vec<u32> {
        if self.costs[target as usize] == UNREACHED {
            return Vec::new();
        }
        let mut path = vec![target];
        let mut node = target;
        while node != self.source {
            node = self.previous[node as usize];
            path.push(node);
        }
        path.reverse();
        path
    }
}

fn hash_path(hash: &mut Hash, path: &[u32]) {
    hash.add(path.len() as u32);
    for &node in path {
        hash.add(node);
    }
}

fn main() {
    let network = Network::new();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..DEPOTS {
            let tree = network.dijkstra(rng.below(JUNCTIONS as u32));
            for &cost in &tree.costs {
                hash.add(cost);
            }
            for _ in 0..DESTINATIONS {
                hash_path(&mut hash, &tree.path_to(rng.below(JUNCTIONS as u32)));
            }
        }
        for _ in 0..PAIRS {
            let source = rng.below(JUNCTIONS as u32);
            let route = network.a_star(source, rng.below(JUNCTIONS as u32));
            hash.add(route.cost);
            hash.add(route.settled);
            hash_path(&mut hash, &route.path);
        }
        hash.value()
    });
}
