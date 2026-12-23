# dyn-template

An HTML template engine written by hand, rendering dynamic creatives for many screens.

## Language

- `{{path | filter:arg | filter}}` writes a value, HTML-escaped after the filters. A path is `this` or names joined by dots.
- `{{#each path}}…{{/each}}` renders its body per list item. `{{#if path}}…{{else}}…{{/if}}`; `else` is optional.
- A path's first name is looked up in the innermost scope that has it: the current `each` item, its outer items, the screen, the feed. `this` is the innermost scope itself.
- False: a missing value, `false`, `0`, `""` and an empty list. Everything else is true.
- Text of a value: strings and integers as they are, `true`/`false`; a missing value, a list or an object is empty.
- Filters: `upper`; `money:CUR` (integer cents, `€1,234.50`, `£…`, otherwise `SEK 1,234.50`); `pad:N` (zeros on the left); `date:day|time|iso` (epoch seconds from 1970, UTC: `Wed 23 Dec`, `14:05`, `2026-12-23`). `money` and `date` of anything but an integer are empty.
- Escapes: `&amp;` `&lt;` `&gt;` `&quot;` `&#39;`.
- An unknown filter or tag, an empty name in a path, or an unclosed or mismatched block is an error when parsing.

## Work

- Pool: `makePool(5000, 1)`. The five templates (weather, departures, menu, offers, fixtures) are string literals in `templates.*`.
- One iteration, with `Rng(i)`: parse the templates; build one feed of nested lists and maps for each of the 12 countries (see `makeFeed` for the order of the draws); then render 4000 creatives. Creative `n` is template `n % 5` for screen `below(5000)`, with the scopes feed of the screen's country, then `{screen: {…}}`.
- The parser is a recursive descent over the source; the renderer walks the tree and appends to one string per creative. Escaping copies the runs between special characters.
- Hash, per creative, encoded as it would go to the player: its number of bytes in UTF-8; when `i % 8 == 7`, every byte and then their number.

## Bun's own library

`Bun.escapeHTML` in place of the escaping written by hand. It writes `&#x27;` for an apostrophe, one byte more than `&#39;`. Nothing else differs, and Bun has nothing for the rest of the engine.
