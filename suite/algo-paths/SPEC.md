# algo-paths

Shortest paths on a road network of 40,000 junctions: Dijkstra from a few depots to everywhere, and A* between many pairs.

- **Network.** 200 x 200 junctions, numbered row by row, from `Rng(1)`. First every junction draws its position in metres: `x = 250 * column + below(151)`, then `y = 250 * row + below(151)`. Then every junction in turn may get roads to its right, lower and lower-right neighbour, in that order:
  - to the right in every 20th row and down in every 20th column runs a main road: both ways, pace 2, nothing is drawn;
  - otherwise it draws a fate, `below(20)`. Below 3 (below 17 for the diagonal) there is no road. 18 is one-way from this junction, 19 one-way towards it, the rest go both ways. A road then draws its pace, `3 + below(4)`.
- A road costs its straight length in metres, rounded up, times its pace. All costs are integers.
- The network is three integer arrays: where each junction's roads start, and the end and the cost of each road (a stable counting sort by the junction it leaves).
- **Queue.** A binary heap written by hand in every language, of pairs `{ priority, node }`: lower priority first, then lower node. There is no decrease-key: a better way pushes another entry, and the outdated one is skipped when it comes up. Only a strictly cheaper way replaces a known one, so an entry never occurs twice, the order is total, and so are the paths.
  Haskell has the same heap, in an unboxed mutable vector in `ST`.
  Java's pairs are records in an `ArrayList`, so objects, as in TypeScript.
  So are OCaml's, in a `Dynarray`.
  Arnie's are records in a list. Each search has the heap written out, as a function can't change its caller's list.
- **Dijkstra** returns the cost of every junction (2^31 - 1 if unreachable) and its predecessor. The priority is the cost.
- **A\*** adds a bound to the cost: the straight distance to the target in metres, rounded down, times 2, the best pace there is. `floor(a + b) <= ceil(a) + floor(b)`, so the bound never falls by more than a road costs. That makes it consistent, and a junction is final once it leaves the queue. The search ends when the target does.
- One iteration, from `Rng(i)`: 3 depots (`below(40_000)`), each with a Dijkstra and then 50 drawn destinations; then 24 pairs for A*, start before target. The network does not change.
- Hash: per depot the cost of every junction, and for each destination the path. Per pair the cost, the number of junctions settled, and the path. A path is its number of junctions and then each of them from start to end; without a route it is a 0.
