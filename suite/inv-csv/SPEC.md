# inv-csv

Ingest a partner's CSV feed of 20,000 frames: parse, validate, normalise, dedupe, and report every fault with its line.

## The feed (setup)

One row per screen of `makePool(20_000, 2)`, written by `Rng(77)`; no header. The columns are code, name, country, city, lat, lon, venue, size, floor, impressions, hours, tags. ASCII only. The generator (`makeFeed`) makes this mess:

- needless quotes, commas, doubled quotes and line breaks inside quotes, whitespace around cells and around quotes;
- CRLF and LF mixed, blank lines, decimal commas, thousands separators, lower case, other spellings of venues, sizes and hours;
- cells that are empty or invalid, rows with a cell too few or too many, text after a closing quote, repeated frames;
- a last row that is cut off inside a quoted cell.

One iteration drops the first `Rng(i).below(5000)` frames from the text (a slice, not a copy) and ingests the rest. Lines count from 1 at the start of the slice.

## Parser

A state machine over single characters: `start` (only spaces so far), `bare`, `quoted`, `closed` (behind a quote that ends the cell, unless another quote follows at once). A cell is a slice of the input; only a cell with doubled quotes is put together from pieces. A row is malformed if text follows a closing quote or the input ends inside quotes. Blank rows are skipped, but their lines count. A row's line is the one it starts on.

## Validation

A malformed row, or one without exactly 12 cells, gives one error. Otherwise each cell is trimmed and checked, in column order, and every bad cell gives an error: `missing` if empty (tags may be), else `invalid` with the trimmed text.

- code: upper case, `SCR-` and six digits. name, city: runs of whitespace become one space.
- country: upper case, `UK` means `GB`, must be in `COUNTRIES`. venue: lower case, spaces and hyphens become `_`, must be in `VENUES`.
- decimal: digits, optional `-`, at most one point or comma. lat within 90, lon within 180, floor above 0 and stored in cents (`floor(x * 100 + 0.5)`).
- count: 1 to 9 digits; spaces, commas and apostrophes between them are ignored. Used for impressions, both sides of the size (`x` or `X`) and hours.
- hours: `24h`, or open and close with a `-` between, each with an optional `:00`; open < close <= 24.
- tags: split at `|`, trimmed, lower case, empty ones dropped, each must be in `TAGS`; sorted, without repeats.

The first valid row for a code wins; later ones give a `duplicate` error with the line of the first.

## Hash

The number of frames, then per frame lat, lon, width, height, floor, impressions, open, close and the number of tags; for every eighth frame also code, name, country, city, venue and the tags. Then the number of errors, and per error its kind (`columns` 0, `malformed` 1, `missing` 2, `invalid` 3, `duplicate` 4), line and details: cells found; nothing; column; column and text; code and first line.
