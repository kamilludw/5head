# lang-immutable

A reducer over nested state that never changes in place: 200 campaigns with line items with creatives. Every action gives a new state that shares all it did not touch with the one before, and the last 50 states are kept to undo and redo. TypeScript spreads objects, Go copies structs and slices of pointers, Rust copies vectors of `Rc`, Haskell copies boxed vectors. OCaml copies records and arrays. C# copies records and `ImmutableArray`s, Java copies records and `ArrayList`s. Arnie, where every value is immutable, copies records and lists.

- **State**: a revision and the campaigns. Campaign: id, name, budget, paused, line items. Line item: id, bid, impressions, creatives. Creative: id, weight, approved.
- **First state**, from `Rng(5)`; every round starts from it. Ids count up from 1 over everything, in the order in which things are drawn. Per campaign: its id, name `Campaign <id>`, budget `1000 * (1 + below(500))`, not paused, `4 + below(9)` line items. Per line item: id, bid `100 + below(900)`, no impressions, `1 + below(6)` creatives. Per creative: id, weight `1 + below(10)`, approved if `below(2) == 1`.
- **Update.** To change something, find its campaign by id with a scan, then its line item, then its creative. Copy the one that changes, and on the way back copy each list with the new entry in place of the old and each owner with the new list. The state gets revision + 1. If nothing would change, the action gives back the same state.
- **History**: `past` (at most 50, the oldest is dropped), `present`, `future`. A new state pushes the present to the past and clears the future; an action without effect leaves all three alone. Undo and redo move one state across and do nothing if there is none.
- One iteration draws from `Rng(i)`, 40,000 steps. A step draws `below(50)`.
  - 0: undo `u = 1 + below(60)` times, then redo `below(u + 1)` times.
  - Otherwise one action. It draws a campaign of the present by index, a line item of it, a creative of that, then `below(11)`:

| draw | action |
|---|---|
| 0 | rename the campaign to `Campaign <below(1000)>` |
| 1 | set its budget to `1000 * (1 + below(500))` |
| 2 | set paused to `below(2) == 1`; no effect if it is so already |
| 3 | add a line item at the end: next id, bid `100 + below(900)`, with one creative: next id, weight `1 + below(10)`, not approved |
| 4 | remove the line item; no effect if it is the only one |
| 5 | set its bid to `100 + below(900)` |
| 6 | add `1 + below(1000)` to its impressions |
| 7 | add a creative at the end: next id, weight `1 + below(10)`, not approved |
| 8 | remove the creative; no effect if it is the only one |
| 9 | set its weight to `1 + below(10)` |
| 10 | approve it; no effect if it is so already |

  Ids of new things go on from the first state's, and are not given back by undo.
- Hash: after every 2,000 steps the whole present state: its revision; per campaign id, name, budget, paused, number of line items; per line item id, bid, impressions, number of creatives, sum of the weights of the approved ones. At the end, for every state of the past, the oldest first: its revision, the sum of all budgets and the sum of all impressions. A state that was changed in place would show here.
