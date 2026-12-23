use lib::{Hash, Rng, run};

const DEGREE: usize = 16;
const MIN_KEYS: usize = DEGREE - 1;
const MAX_KEYS: usize = 2 * DEGREE - 1;

const KEYS: u32 = 150_000;
const LOADS: u32 = 90_000;
const CHURNS: u32 = 150_000;
const SCANS: u32 = 750;
const SCAN_WIDTH: u32 = 2000;

/// `children[k]` holds what lies between `keys[k - 1]` and `keys[k]`; a leaf has none.
#[derive(Default)]
struct Node {
    keys: Vec<u32>,
    values: Vec<u32>,
    children: Vec<Node>,
}

impl Node {
    fn is_leaf(&self) -> bool {
        self.children.is_empty()
    }

    fn get(&self, key: u32) -> Option<u32> {
        match self.keys.binary_search(&key) {
            Ok(at) => Some(self.values[at]),
            Err(_) if self.is_leaf() => None,
            Err(at) => self.children[at].get(key),
        }
    }

    /// Returns the value replaced. May leave this node with one key too many.
    fn insert(&mut self, key: u32, value: u32) -> Option<u32> {
        match self.keys.binary_search(&key) {
            Ok(at) => Some(std::mem::replace(&mut self.values[at], value)),
            Err(at) if self.is_leaf() => {
                self.keys.insert(at, key);
                self.values.insert(at, value);
                None
            }
            Err(at) => {
                let replaced = self.children[at].insert(key, value);
                self.split_if_overfull(at);
                replaced
            }
        }
    }

    fn split_if_overfull(&mut self, at: usize) {
        let child = &mut self.children[at];
        if child.keys.len() <= MAX_KEYS {
            return;
        }
        let right = Node {
            keys: child.keys.split_off(DEGREE + 1),
            values: child.values.split_off(DEGREE + 1),
            children: if child.is_leaf() { Vec::new() } else { child.children.split_off(DEGREE + 1) },
        };
        self.keys.insert(at, child.keys.remove(DEGREE));
        self.values.insert(at, child.values.remove(DEGREE));
        self.children.insert(at + 1, right);
    }

    /// Returns the value removed. May leave this node with one key too few.
    fn remove(&mut self, key: u32) -> Option<u32> {
        let found = self.keys.binary_search(&key);
        if self.is_leaf() {
            let at = found.ok()?;
            self.keys.remove(at);
            return Some(self.values.remove(at));
        }
        let (at, removed) = match found {
            Ok(at) => {
                let (last_key, last_value) = self.children[at].remove_last();
                self.keys[at] = last_key;
                (at, Some(std::mem::replace(&mut self.values[at], last_value)))
            }
            Err(at) => (at, self.children[at].remove(key)),
        };
        self.top_up(at);
        removed
    }

    fn remove_last(&mut self) -> (u32, u32) {
        if self.is_leaf() {
            let at = self.keys.len() - 1;
            return (self.keys.remove(at), self.values.remove(at));
        }
        let at = self.children.len() - 1;
        let last = self.children[at].remove_last();
        self.top_up(at);
        last
    }

    /// Gives the child at `at` a key from a sibling, or merges the two, if it has too few.
    fn top_up(&mut self, at: usize) {
        if self.children[at].keys.len() >= MIN_KEYS {
            return;
        }
        if at > 0 && self.children[at - 1].keys.len() > MIN_KEYS {
            self.move_right(at - 1);
        } else if at < self.keys.len() && self.children[at + 1].keys.len() > MIN_KEYS {
            self.move_left(at);
        } else {
            self.merge_around(at.saturating_sub(1));
        }
    }

    /// The last entry of the child left of key `at` goes up, and that key down to the right.
    fn move_right(&mut self, at: usize) {
        let left = &mut self.children[at];
        let last = left.keys.len() - 1;
        let key = std::mem::replace(&mut self.keys[at], left.keys.remove(last));
        let value = std::mem::replace(&mut self.values[at], left.values.remove(last));
        let child = left.children.pop();

        let right = &mut self.children[at + 1];
        right.keys.insert(0, key);
        right.values.insert(0, value);
        if let Some(child) = child {
            right.children.insert(0, child);
        }
    }

    /// The first entry of the child right of key `at` goes up, and that key down to the left.
    fn move_left(&mut self, at: usize) {
        let right = &mut self.children[at + 1];
        let key = std::mem::replace(&mut self.keys[at], right.keys.remove(0));
        let value = std::mem::replace(&mut self.values[at], right.values.remove(0));
        let child = if right.is_leaf() { None } else { Some(right.children.remove(0)) };

        let left = &mut self.children[at];
        left.keys.push(key);
        left.values.push(value);
        left.children.extend(child);
    }

    fn merge_around(&mut self, at: usize) {
        let right = self.children.remove(at + 1);
        let left = &mut self.children[at];
        left.keys.push(self.keys.remove(at));
        left.keys.extend(right.keys);
        left.values.push(self.values.remove(at));
        left.values.extend(right.values);
        left.children.extend(right.children);
    }

    fn scan(&self, from: u32, to: u32, visit: &mut impl FnMut(u32, u32)) {
        for at in self.keys.partition_point(|&key| key < from).. {
            if !self.is_leaf() {
                self.children[at].scan(from, to, visit);
            }
            if at == self.keys.len() || self.keys[at] >= to {
                return;
            }
            visit(self.keys[at], self.values[at]);
        }
    }

    fn height(&self) -> u32 {
        1 + self.children.first().map_or(0, Node::height)
    }

    fn count_nodes(&self) -> u32 {
        1 + self.children.iter().map(Node::count_nodes).sum::<u32>()
    }
}

#[derive(Default)]
struct BTree {
    root: Node,
}

impl BTree {
    fn get(&self, key: u32) -> Option<u32> {
        self.root.get(key)
    }

    /// Returns the value replaced.
    fn insert(&mut self, key: u32, value: u32) -> Option<u32> {
        let replaced = self.root.insert(key, value);
        if self.root.keys.len() > MAX_KEYS {
            let old = std::mem::take(&mut self.root);
            self.root.children.push(old);
            self.root.split_if_overfull(0);
        }
        replaced
    }

    /// Returns the value removed.
    fn remove(&mut self, key: u32) -> Option<u32> {
        let removed = self.root.remove(key);
        if self.root.keys.is_empty()
            && let Some(child) = self.root.children.pop()
        {
            self.root = child;
        }
        removed
    }

    /// Visits the entries with `from <= key < to` in ascending order.
    fn scan(&self, from: u32, to: u32, mut visit: impl FnMut(u32, u32)) {
        self.root.scan(from, to, &mut visit);
    }
}

fn add(hash: &mut Hash, value: Option<u32>) {
    hash.add_int(value.map_or(-1, i64::from));
}

fn main() {
    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        let mut tree = BTree::default();

        for n in 0..LOADS {
            add(&mut hash, tree.insert(rng.below(KEYS), n));
        }

        let mut inserts = LOADS;
        for _ in 0..CHURNS {
            let kind = rng.below(4);
            let key = rng.below(KEYS);
            match kind {
                0 => {
                    add(&mut hash, tree.insert(key, inserts));
                    inserts += 1;
                }
                1 => add(&mut hash, tree.get(key)),
                _ => add(&mut hash, tree.remove(key)),
            }
        }

        for _ in 0..SCANS {
            let from = rng.below(KEYS);
            let (mut count, mut total) = (0, 0);
            tree.scan(from, from + 1 + rng.below(SCAN_WIDTH), |_, value| {
                count += 1;
                total += value;
            });
            hash.add(count);
            hash.add(total);
        }

        let mut keys = Vec::new();
        tree.scan(0, KEYS, |key, _| keys.push(key));
        for &key in keys.iter().skip(1).step_by(2) {
            add(&mut hash, tree.remove(key));
        }

        hash.add(tree.root.height());
        hash.add(tree.root.count_nodes());
        tree.scan(0, KEYS, |key, value| {
            hash.add(key);
            hash.add(value);
        });
        hash.value()
    });
}
