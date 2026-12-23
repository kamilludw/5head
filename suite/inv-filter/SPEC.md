# inv-filter

What an inventory screen does on every click: filter 50,000 screens, count facets, sort, return a page.

- Pool: `makePool(50_000, 1)`.
- One iteration draws 10 queries from `Rng(i)`, in this order: `country` index (`below(12)`), `venueA` and `venueB` indexes (`below(16)` each), `category` (`below(24)`), `maxFloor` (`500 + below(1500)`), `minImpressions` (`below(100_000)`), `tag` index (`below(32)`), `portrait` (`below(2) == 1`), `page` (`below(5)`).
- A screen matches if it is **not** in `country`, its venue is neither `venueA` nor `venueB`, it does not block `category`, `floorCents <= maxFloor`, `weeklyImpressions >= minImpressions`, it has no `tag`, and it is portrait if `portrait`.
- Facets over the matches: count by country, venue and city, in hash maps keyed by string.
- Sort matches by `weeklyImpressions` descending, then id. The page is 50 screens from `page * 50`.
- Hash, per query: the number of matches; each facet map in key order (key, count); the ids of the page.
