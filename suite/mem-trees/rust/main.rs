use lib::{Hash, Rng, run};

const LARGE_DEPTH: u32 = 22;
/// Depth and number of trees; about the same number of nodes for each depth.
const BATCHES: [(u32, u32); 4] = [(4, 16_000), (8, 1240), (12, 100), (16, 8)];
const DESCENTS: u32 = 20;
const DESCENT_STEPS: u32 = 8;

struct Node {
    value: u32,
    left: Option<Box<Node>>,
    right: Option<Box<Node>>,
}

impl Node {
    fn grow(rng: &mut Rng, depth: u32) -> Box<Self> {
        let value = rng.below(1_000_000);
        let left = Self::grow_child(rng, depth);
        let right = Self::grow_child(rng, depth);
        Box::new(Self { value, left, right })
    }

    fn grow_child(rng: &mut Rng, parent_depth: u32) -> Option<Box<Self>> {
        if parent_depth == 0 || rng.below(16) == 0 {
            return None;
        }
        Some(Self::grow(rng, parent_depth - 1))
    }

    fn descend(&self, rng: &mut Rng) -> &Self {
        let mut node = self;
        for _ in 0..DESCENT_STEPS {
            let child = if rng.below(2) == 0 { &node.left } else { &node.right };
            let Some(child) = child else { break };
            node = child;
        }
        node
    }

    fn count(&self) -> u32 {
        let count = |child: &Option<Box<Self>>| child.as_ref().map_or(0, |child| child.count());
        1 + count(&self.left) + count(&self.right)
    }

    /// Depends on every value and on the shape.
    fn mix(&self) -> u32 {
        let mix = |child: &Option<Box<Self>>| child.as_ref().map_or(1, |child| child.mix());
        self.value.wrapping_add(mix(&self.left).wrapping_mul(31)).wrapping_add(mix(&self.right).wrapping_mul(17))
    }
}

fn main() {
    let large = Node::grow(&mut Rng::new(1), LARGE_DEPTH);

    run(|i| {
        let mut rng = Rng::new(i + 10);
        let mut hash = Hash::default();
        for (depth, trees) in BATCHES {
            for _ in 0..trees {
                let tree = Node::grow(&mut rng, depth);
                hash.add(tree.count());
                hash.add(tree.mix());
            }
        }
        for _ in 0..DESCENTS {
            hash.add(large.descend(&mut rng).mix());
        }
        hash.value()
    });
}
