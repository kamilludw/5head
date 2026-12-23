# mem-trees

Millions of small objects with short lives beside a large structure that stays: binary trees are built, walked and dropped, while one tree of about two million nodes is alive all the time.

- A node is an object with a `value` and two children, `left` and `right`, either of which may be missing. Every node is an allocation of its own (`Option<Box<Node>>` in Rust).
- `grow(rng, depth)` makes a node with `value = below(1,000,000)`. If `depth > 0`, it then draws `below(16)` and, unless that is 0, grows the left child with `depth - 1`; after that the same for the right child. So trees differ in size and shape.
- `count(tree)` is the number of nodes. `mix(tree)` depends on shape and order: `value + 31 * mix(left) + 17 * mix(right)` modulo 2^32, and 1 for a missing child. Both are recursive.
- Setup: the large tree is `grow(Rng(1), 22)`.
- One iteration, from `Rng(i + 10)`:
  1. For each pair of depth and number `(4, 16,000)`, `(8, 1240)`, `(12, 100)`, `(16, 8)`, which come to about the same number of nodes each: grow that many trees of that depth one after the other. Each is counted and mixed, then dropped before the next.
  2. 20 times, go down the large tree from its root: up to 8 steps, each to the left if `below(2)` is 0, otherwise to the right, stopping early if that child is missing. `mix` the subtree found.
- Hash: count and mix of every short-lived tree, then the 20 mixes.
