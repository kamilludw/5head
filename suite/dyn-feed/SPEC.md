# dyn-feed

Four live JSON feeds decide which variant of a creative each screen shows.

## Input

- Pool: `makePool(25_000, 1)`. Cities are the pool's, in order of appearance.
- Seven snapshots of the feeds, as text, taken three hours apart, from `Rng(100 + s)`; see `makeSnapshot` for the draws.
  - weather: two observations per city, with raw condition codes, broken sensors (`9999`) and nulls.
  - fixtures: 200 matches by country, some live without a score, some with an unknown status.
  - stock: per store (one per city, every tenth reported twice) a level for each of the 12 products; some are negative.
  - prices: per country and product, with an optional list price and an expiry.
- In snapshots 0 to 3 the feed of that number (in the order above) lost its last two characters.

## One iteration

The snapshot is `i % 7`, and `now` is when it was taken plus `Rng(i).below(1800)` seconds.

1. Parse each feed into typed records. Text that does not parse, or has a wrong type, makes the whole feed unavailable, which leaves it empty.
2. Normalise each feed into a hash map. Invalid records are counted and dropped.
   - weather, by city: condition codes become `sun cloud rain snow fog`; an unknown code or a temperature that is null or outside ±60.0° is invalid. The newest observation wins, the earlier record on a tie.
   - fixtures, by country, sorted by kick-off then id: a live match without a score or an unknown status is invalid; final and postponed matches are left out.
   - stock, by city, the newest report as with weather: available is `max(0, qty - reserved)`; a negative quantity is invalid.
   - prices, by country and product: a price of 0 or less is invalid. The discount is `floor((list - price) * 100 / list)`, 0 without a higher list price.
3. For every screen, take campaign `(id + i) % 4` and look up its live data: the city's weather, the country's first live match or else the next one to kick off, the campaign product's stock and price. Weather, matches and stock older than the campaign's limit are stale, as are expired prices; stale data counts as absent.
4. The first variant whose conditions all hold wins; the last one has none. A condition on absent data fails. `hours` is local time (whole-hour offset per country, no summer time).
5. Serialise one document: the state of each feed, then per screen the variant, its rank, the data to show (absent fields left out), the stale feeds, and until when the decision holds: the next full hour or the first expiry of the data used.

Hash of the document: its number of bytes in UTF-8; when `i % 8 == 7`, every byte and then their number. Seven snapshots, not eight, so that those rounds see different ones.
