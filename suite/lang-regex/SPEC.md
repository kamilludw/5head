# lang-regex

Six regular expressions over a log, all matches with their groups, and one replacement. The patterns are the same in every language, use ASCII classes only and give the same matches in a backtracking engine and in an automaton: leftmost, alternatives in order, greedy, no group inside a repetition, no group that may stay unset.

| Name | Pattern |
|---|---|
| date | `([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z` |
| url | `(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)` |
| email | `([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)` |
| price | `(EUR\|GBP\|SEK) ([0-9]+)\.([0-9]{2})` |
| ip | `\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b` |
| tag | `#([a-z][a-z0-9_]*)` |

Haskell's `regex-tdfa` follows POSIX, leftmost and longest, which matches the same text here. It has no `(?:...)`, so in `email` that is a third group that nobody reads, and no replacement, so that is put together from the offsets of the matches.

- Setup: a log of 40,000 ASCII lines, about 4 MB, from `Rng(1)`, each ending with a line feed, and the offset where each line starts. A line is `date LEVEL text`; it draws the date, the level (`below(4)`), the kind of text (`below(8)`), then what the text needs, from left to right:
  - 0 `GET url from ip took N ms`, N `below(900)`
  - 1 `bid price for ip #tag #tag`
  - 2 `mail from email to email sent`
  - 3 `invoice N total price due date`, N `below(100000)`
  - 4 `player ip restarted, version 4.N.N build N`, N `below(20)`, `below(100)` and `below(10000)`
  - 5 `redirect page to url`
  - 6 `skipped #N, not a price: EUR N, not an address: N@ or 1.2.3`, N `below(100)`, `below(500)`, `below(1000)`
  - 7 `queue has N entries, N screens are waiting`, N `below(5000)` and `below(300)`
- The parts: date `2026-MM-DDThh:mm:ssZ` with `1 + below(12)`, `1 + below(28)`, `below(24)`, `below(60)`, `below(60)`; page: `below(5)` (0: `http`, otherwise `https`), `://`, a host (word, `.`, domain), then 1 + `below(3)` times `/` and a word; url: a page, `?`, then 1 + `below(4)` times word `=` `below(1000)`, joined with `&`; email: word, `.` or `+` (`below(2)`), word, `@`, domain; price: currency (`below(3)`), space, `below(5000)`, `.`, two digits `below(100)`; ip: four numbers `below(300)`, so that some are no addresses; tag: `#`, a word, `_`, `below(20)`. The words and domains are in the sources.
- One iteration takes 13,000 lines (about 1.3 MB) from line `Rng(i).below(27,001)` on, as one string. Each pattern goes over all of it:
  - date: matches per month, the sum of the seconds since midnight;
  - url: per host the matches, the parameters (query split at `&`) and the bytes of the paths; how many are `https`;
  - email: matches per domain, the sum of the lengths of the names;
  - price: per currency the matches and the sum in cents;
  - ip: the address as a uint32 if all four numbers are below 256, otherwise it counts as bad;
  - tag: matches per tag.
- Then every e-mail address in the text is replaced with `***@$2`.
- Hash, in this order: 12 month counts, the seconds; per host in ASCII order name, matches, parameters, path bytes; the `https` count; per domain in order name and matches; the length of the names; per currency in order name, matches and cents; every good address as it is found, then the number of bad ones; per tag in order name and matches; the replaced text: its number of bytes; when `i % 8 == 7`, every byte and then their number.
