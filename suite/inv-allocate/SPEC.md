# inv-allocate

Guaranteed campaigns were sold a number of impressions. Share the week's free inventory between them so that as much as possible is delivered, as cheaply as possible, and say who falls short.

- Pool: `makePool(600, 4)`. Dayparts start at hours 0, 6, 10, 16 and 20. A slot is a screen in a daypart; its capacity is the sum of `hourlyImpressions` over the week, in blocks of 1,000, rounded down. Slots with no capacity are left out, so there are roughly 2,500.
- One iteration draws from `Rng(i)`:
  1. the free blocks of every slot, in screen then daypart order: `capacity - floor(capacity * below(60) / 100)`;
  2. 60 campaigns, each: `goal` (`100 + below(900)` blocks), for each country whether it is targeted (`below(4) == 0`), for each venue a penalty (`below(12)`; 8 or more means not targeted), `dayparts` bit mask (`1 + below(31)`), `category` (`below(24)`).
- Network: source -> campaign (capacity goal, cost 0) -> slot (capacity goal, cost `1 + floor(floorCents / 200) + penalty` per block) -> sink (capacity free blocks, cost 0). A campaign reaches the slots of screens in its countries and venues that do not block its category, in its dayparts. Edges are added in this order: all slots to the sink; then for each campaign, the source edge and its slots. The order decides which of several equally good answers comes out.
- Min-cost max-flow by the primal-dual method. Repeat until the sink is out of reach:
  1. shortest distances under reduced costs from the source to the sink, with one bucket per distance (Dial's variant of Dijkstra: costs are small integers); add them to the potentials, capped at the distance of the sink;
  2. on the edges whose reduced cost is now 0, Dinic: breadth-first levels, then a depth-first blocking flow, until no path is left.
- Allocation: a row per campaign and slot with flow, ordered by blocks descending, screen id, daypart; campaigns ordered by shortfall descending, id.
- Hash: total blocks and cost; per campaign its id, delivered blocks, shortfall, number of different screens and average cost (a double, 0 if nothing was delivered); per row the screen id, daypart and blocks.
