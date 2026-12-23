# inv-rollup

A cube: what the pool offers and has sold, summed over all 16 combinations of country, venue, size and hour block.

- Setup: `makePool(8000, 9)`. A screen gives one cell for each of the six blocks of four hours (`00-04` to `20-24`) in which it expects anyone at all: its `hourlyImpressions` in those hours, summed over the week. Cells are in the order of screens, then blocks. The size of a screen is the text `<width>x<height>`.
- One iteration draws from `Rng(i)`: `maxFloor` (`800 + below(1200)`) and `busy` (`20 + below(60)`). Cells of screens with `floorCents <= maxFloor` count. Each of them, in order, draws the share that is sold, `min(busy + below(41), 100)` per cent, which gives `sold = floor(impressions * share / 100)` and `revenue = floor(sold * floorCents / 1000)` in cents.
- A combination is a mask from 0 to 15: bit 3 keeps the country, bit 2 the venue, bit 1 the size, bit 0 the block. Every combination has a hash map of its own. A cell adds to one group in each, under the key `country|venue|size|block`, a string made anew each time, with `*` for what the mask leaves out.
- A group sums cells, impressions, sold and revenue, and keeps the highest floor.
- The report lists the combinations by mask and the groups of each by revenue, highest first, then by key. A line has the group's fill (`sold / impressions`), its price per thousand (`revenue * 1000 / sold`, 0 if nothing is sold) and the share of all revenue that it and the lines above it in its combination bring in (0 if there is no revenue).
- Hash: the number of lines, then per line the key, the four sums, the highest floor and the three ratios.
