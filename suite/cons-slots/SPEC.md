# cons-slots

Fill the advertising loops of 250 screens: one creative per slot, under rules on duration, adjacency, category exclusion, caps, guarantees and pinned slots. A constraint solver with a node limit; some loops cannot be filled.

- Pool: `makePool(2_000, 5)`. One iteration draws from `Rng(i)`, 250 times: a screen (`below(2000)`), then a loop in the order of `drawLoop`.
- **Loop.** 20-28 slots of 10, 15 or 20 seconds, 24-32 creatives of 16 advertisers in 12 categories, two pairs of categories that exclude each other, up to 3 pinned slots. The loop repeats all hour, so the most plays per loop is the creative's hourly cap over the loops per hour, rounded down; it may be 0. A guarantee is the least plays per loop.
- **Rules.**
  - A creative fits a slot of its own length or up to 5 seconds longer.
  - No category that the screen blocks.
  - The loop is cyclic. Neighbours have different categories; the same advertiser is at least 3 slots apart.
  - The two categories of an excluded pair never share a loop.
  - Each creative plays at most its cap and at least its guarantee.
  - Pinned slots hold their creative.
- **Solver.** Backtracking over bitset domains, one 32-bit set of creatives per slot. Pins are placed first, in order.
  - Next slot: the open one with the fewest candidates, then the lowest index.
  - Candidates: first those that are below their guarantee, then the others, each by index.
  - Placing removes from the open slots, in slot order, whatever the rules now bar, and stops at the first slot left empty. After that, every guarantee still owed must have enough open slots that accept it, and all of them together must fit the open slots.
  - Changes go on a trail and are undone from it.
  - It gives up when it is about to try placement 2,001; pins do not count.
- Hash, per loop: the outcome (0 solved, 1 infeasible, 2 gave up), the placements tried, and if solved the creative in each slot.
