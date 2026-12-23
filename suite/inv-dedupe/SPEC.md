# inv-dedupe

Find the screens that a merged feed lists more than once, under names and positions that differ a little.

## The feed (setup)

`Rng(55)` over `makePool(20_000, 4)`. Every screen gives an entry named `<name>, <city> <venue>` at its position. If `below(3) == 0`, `1 + below(3)` copies follow, each drawn like this:

1. `below(6)` picks a pair, whose first occurrence of the long form in the screen's name is shortened: `Street`/`St.`, `Street`/`Str`, `Station`/`Stn`, `Market`/`Mkt`, `Bridge`/`Brg`, `Castle`/`Cstl`.
2. `below(3)` picks the layout: `<venue> <name> (<city>)`, `<name>, <city> - <venue>` or `The <venue> screen, <name>, <city>`.
3. `below(8)` picks a letter to replace everywhere: `a`/`å`, `o`/`ø`, `e`/`é`, `u`/`ü`; 4 to 7 replace nothing.
4. `below(4)`: 0 makes it upper case, 1 lower case.
5. `below(4)`, then `at = below(length - 1)`: 0 swaps the characters at `at` and `at + 1`, 1 drops the one at `at`.
6. Latitude, then longitude: plus `(float() - 0.5) * 0.0012`.

The entries are shuffled (from the last index `n` down to 1, swap with `below(n + 1)`) and then numbered from 1.

## Work

One iteration draws from `Rng(i)` where its 20,000 consecutive entries start (`below(entries - 20_000)`) and the threshold (`0.55 + float() * 0.25`).

- Normalise the name: lower case; accented letters become plain ones; every other character outside `a-z0-9` becomes a space; split into words; drop `the`, `screen` and `digital`; spell out the short forms (`st` and `str` are `street`); join with single spaces.
- Trigrams of the name with a space on both sides, each a number in base 37 (space 0, `a` 1, `0` 27), as a sorted list without repeats.
- Entries go into a hash map from grid cell (0.0025 degrees, from latitude 36 and longitude -10) to a list. An entry is first compared with the earlier ones in the 3 x 3 cells around its own, by row, column and position in the list. 100 m is less than a cell up to latitude 66.
- Two entries no more than 100 m apart are compared: `dy = dLat * 111195`, `dx = dLon * 111195 * cos(lat)` with the latitude of the later entry. They match if the Jaccard similarity of their trigrams (shared / all) reaches the threshold.
- Matches are joined by union-find with path halving; the earliest entry of a cluster is its root. The survivor of a cluster is the entry with the longest normalised name, the first of equals.
- Hash: the pairs compared, the pairs matched, the sum of the matched similarities (in the order found); then per cluster of at least two, by root: the root's id, the size, the survivor's id and its normalised name.
