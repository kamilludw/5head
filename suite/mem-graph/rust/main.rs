use std::cmp::Reverse;

use lib::{Hash, Rng, run};

const NODES: usize = 300_000;
const REWIRES: usize = 40_000;
const REPLACEMENTS: usize = 4000;
const SEARCHES: usize = 60;
const SEARCH_LIMIT: usize = 1500;
const WALK_STEPS: usize = 50_000;

struct Node {
    id: u32,
    score: u32,
    /// Places in `Graph::nodes`.
    neighbours: Vec<usize>,
    /// The number of the last search that reached this node.
    seen_by: u32,
}

impl Node {
    /// The last neighbour moves into the gap.
    fn remove_neighbour(&mut self, neighbour: usize) {
        let at = self.neighbours.iter().position(|&other| other == neighbour).expect("links go both ways");
        self.neighbours.swap_remove(at);
    }
}

struct Hub {
    id: u32,
    total: u32,
}

#[derive(Default)]
struct Graph {
    nodes: Vec<Node>,
    links: u32,
    next_id: u32,
    searches: u32,
}

impl Graph {
    fn new(size: usize, rng: &mut Rng) -> Self {
        let mut graph = Self::default();
        for _ in 0..size {
            let node = graph.create_node(rng);
            graph.nodes.push(node);
        }
        for place in 0..size {
            graph.link_randomly(place, 4, rng);
        }
        graph
    }

    fn random_place(&self, rng: &mut Rng) -> usize {
        rng.below(self.nodes.len() as u32) as usize
    }

    fn random_neighbour(&self, place: usize, rng: &mut Rng) -> Option<usize> {
        let neighbours = &self.nodes[place].neighbours;
        if neighbours.is_empty() {
            return None;
        }
        Some(neighbours[rng.below(neighbours.len() as u32) as usize])
    }

    fn rewire(&mut self, rng: &mut Rng) {
        let place = self.random_place(rng);
        let Some(old) = self.random_neighbour(place, rng) else { return };
        let target = self.random_place(rng);
        self.unlink(place, old);
        self.link(place, target);
    }

    fn replace(&mut self, place: usize, rng: &mut Rng) {
        let node = self.create_node(rng);
        let old = std::mem::replace(&mut self.nodes[place], node);
        for &neighbour in &old.neighbours {
            self.nodes[neighbour].remove_neighbour(place);
        }
        self.links -= old.neighbours.len() as u32;
        self.link_randomly(place, 8, rng);
    }

    /// Breadth first; stops at `limit` nodes.
    fn search(&mut self, start: usize, limit: usize) -> Vec<usize> {
        self.searches += 1;
        self.nodes[start].seen_by = self.searches;
        let mut found = vec![start];
        let mut next = 0;
        while next < found.len() {
            for n in 0..self.nodes[found[next]].neighbours.len() {
                let neighbour = self.nodes[found[next]].neighbours[n];
                if self.nodes[neighbour].seen_by == self.searches {
                    continue;
                }
                self.nodes[neighbour].seen_by = self.searches;
                found.push(neighbour);
                if found.len() == limit {
                    return found;
                }
            }
            next += 1;
        }
        found
    }

    /// The node whose neighbours have the highest total score.
    fn find_hub(&self, places: &[usize]) -> Hub {
        let hubs = places.iter().map(|&place| {
            let node = &self.nodes[place];
            Hub { id: node.id, total: node.neighbours.iter().map(|&neighbour| self.nodes[neighbour].score).sum() }
        });
        hubs.max_by_key(|hub| (hub.total, Reverse(hub.id))).expect("a search finds at least its start")
    }

    fn create_node(&mut self, rng: &mut Rng) -> Node {
        let id = self.next_id;
        self.next_id += 1;
        Node { id, score: rng.below(1000), neighbours: Vec::new(), seen_by: 0 }
    }

    fn link_randomly(&mut self, place: usize, times: usize, rng: &mut Rng) {
        for _ in 0..times {
            let target = self.random_place(rng);
            self.link(place, target);
        }
    }

    fn link(&mut self, a: usize, b: usize) {
        if a == b || self.nodes[a].neighbours.contains(&b) {
            return;
        }
        self.nodes[a].neighbours.push(b);
        self.nodes[b].neighbours.push(a);
        self.links += 1;
    }

    fn unlink(&mut self, a: usize, b: usize) {
        self.nodes[a].remove_neighbour(b);
        self.nodes[b].remove_neighbour(a);
        self.links -= 1;
    }
}

fn main() {
    let mut graph = Graph::new(NODES, &mut Rng::new(1));

    run(|i| {
        let mut rng = Rng::new(i + 10);
        let mut hash = Hash::default();
        for _ in 0..REWIRES {
            graph.rewire(&mut rng);
        }
        for _ in 0..REPLACEMENTS {
            let place = graph.random_place(&mut rng);
            graph.replace(place, &mut rng);
        }
        for _ in 0..SEARCHES {
            let start = graph.random_place(&mut rng);
            let found = graph.search(start, SEARCH_LIMIT);
            let hub = graph.find_hub(&found);
            hash.add(found.len() as u32);
            hash.add(graph.nodes[found[found.len() - 1]].id);
            hash.add(hub.id);
            hash.add(hub.total);
        }
        let mut place = graph.random_place(&mut rng);
        for _ in 0..WALK_STEPS {
            place = graph.random_neighbour(place, &mut rng).unwrap_or_else(|| graph.random_place(&mut rng));
            hash.add(graph.nodes[place].id);
        }
        hash.add(graph.links);
        hash.add(graph.next_id);
        hash.value()
    });
}
