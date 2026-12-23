# json-bids

An exchange adapter: bid requests arrive in one OpenRTB-like dialect and leave in a partner's dialect.

## Input

4096 requests as separate texts, 1.3 KB on average and at most 2.4 KB, made in setup by `makeRequest` from `Rng(3)` and the screens of `makePool(4096, 1)`. They are built from generic JSON objects whose keys are written in alphabetical order. Many optional fields are missing, there are fields the adapter ignores, and one request in ten is broken in one of ten ways (the last character cut off, a string for a number, a missing or unknown value). Prices are in millionths of the currency, positions in millionths of a degree, impression multipliers in thousandths.

## One iteration

Translate 3000 requests: number `k` is text `(Rng(i).below(4096) + k) % 4096`, received at `NOW + 60_000 * i + k` ms. For each:

1. Parse the text into a typed request. A syntax error or a wrong type is `malformed`; null is the same as missing.
2. Reject, in this order, with the first reason that applies: `missing_id`; `missing_screen` (no `dooh` or no id in it); `timeout_too_short` (`tmax < 80`, default 300); `unsupported_auction` (`at` other than 1, 2, 3, default 2); `unsupported_currency` (the first of `cur`, default EUR); `unknown_venue` (no known name in `venuetype`); `no_usable_spot`.
3. Map: auction and deal types, venue names, ISO 3166 alpha-3 to alpha-2 countries, IAB categories to the partner's (the part before `-`, unknown ones dropped, each once).
4. A spot is usable if it has a video or a banner, its currency (`bidfloorcur`, default the request's) is known, its floor is not negative, and its durations (default 5 and 15 s; an image has its default only) are in order. Floors become EUR, `floor(price * rate / 1_000_000)`, by default 500 000; a deal's floor defaults to the spot's, and is in the spot's currency; its type defaults to the request's.
5. Derive the reply deadline (`tmax - 20` ms after receipt), when each spot plays (default a minute after receipt), resolution and orientation (from the device, else from the first usable spot), whether a spot is open to all (not a private auction), the sellers of the supply chain, and the totals: spots, impressions and `floor(floor price * impressions / 1_000_000)` summed.
6. Serialise the partner's request, or `{"requestId":…,"rejected":reason}`. Missing optional values are left out.

Hash, per request: its number of bytes in UTF-8; when `i % 8 == 7`, every byte and then their number.
