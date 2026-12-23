# json-huge

Parse one large inventory catalogue, reshape it for a buyer, and serialise the result.

## Input

About 9 MB of JSON, serialised once in setup by `makeCatalogue`: 50 networks, each with 160 sites (one per screen of `makePool(8000, 1)`), each with one to three panels, drawn from `Rng(2)`. It has nested arrays, nulls, a field that is sometimes missing (`photos`), escapes, and text outside ASCII and outside the BMP. All numbers are integers; positions are in millionths of a degree.

## One iteration

`Rng(i)` draws the buyer's query: `minWeekly` (`below(100_000)`), `excludedVenue` (index `below(16)`), `budget` (`below(100_000)`), `markupPct` (`below(40)`).

1. Parse the text into typed records. Every field is checked.
2. Turn every panel with `weekly >= minWeekly`, in a venue that is not excluded, into a flat item: renamed fields, the address, position and notes of its site, the opening hours of the week summed, blocked categories as a bit mask, the rates as an object by daypart (`floor(cpm * (100 + markupPct) / 100)`, without rates whose minimum spend is above the budget), the photo with the most pixels (the first of equals). Null, missing and empty optional values are left out.
3. Group the items by country, city and venue in nested hash maps; sort the groups by name and the items by `weekly` descending, then id. Every group has its number of panels and weekly impressions, a venue also the lowest and highest rate.
4. Summarise each network, also one without matches; sort by `weekly` descending, then id.
5. Serialise the report. Hash its number of bytes in UTF-8; when `i % 8 == 7`, every byte and then their number.
