# mem-graph

A live graph of 300,000 linked objects, such as screens that share an audience. Every round changes links all over it, replaces some of the nodes and walks parts of it.

- A node has an `id`, a `score`, a list of its neighbours and `seenBy`, the number of the last search that reached it. The graph has an array of its nodes; a node keeps its place in it until it is replaced. TypeScript, Go, C# and Java link the objects themselves. Rust uses an arena, as people do: the array holds the nodes, and a neighbour is an index into it. Haskell does the same with a mutable vector of immutable nodes: a change of neighbours writes a new node with a new list. OCaml links the objects themselves. Arnie does as Haskell does, with a list of nodes.
- Links go both ways. `link(a, b)` does nothing if `a` is `b` or already has `b` in its list; otherwise it appends each to the list of the other. `unlink(a, b)` takes each out of the other's list, where the last entry moves into the gap.
- `replace(place)` removes the old node from the lists of all its neighbours, in the order of its own list and again with the last entry moving into the gap. A new node takes the place: the next free `id`, `score = below(1000)`, no neighbours, `seenBy` 0. Then 8 times it is linked with the node at `below(300,000)`.
- Setup, from `Rng(1)`: 300,000 nodes with ids from 0 and `score = below(1000)`; then every node in order is linked 4 times with the node at `below(300,000)`. That makes 8 neighbours on average.
- One iteration, from `Rng(i + 10)`:
  1. 40,000 times: `a` is the node at `below(300,000)`; if it has neighbours, `b` is the one at `below(length)` of its list and `c` the node at `below(300,000)`: `unlink(a, b)`, `link(a, c)`.
  2. 4,000 times: `replace(below(300,000))`.
  3. 60 searches, each breadth first from the node at `below(300,000)`, until 1,500 nodes have been found or there are no more. Nodes count as found when they enter the queue. Among those found, the hub is the one whose neighbours have the highest total score, the lowest id on a tie.
  4. A walk of 50,000 steps from the node at `below(300,000)`: each step goes to the neighbour at `below(length)` of the list, or to the node at `below(300,000)` if there is none.
- Searches are numbered from 1 over all iterations.
- Hash: per search the number of nodes found, the id of the last one, the hub's id and total; the id of the node after every step of the walk; at the end the number of links in the graph, which is kept up to date, and the next free id.
