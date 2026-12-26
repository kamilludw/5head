# lang-errors

Parse 80,000 small records of which 30% are bad. A value that cannot be read is reported where it is found, 3 to 6 calls deep; one level up it is wrapped with the name of its field, and the loop over the lines tells the kinds apart. TypeScript throws and catches classes of `Error`, C# and Java throw and catch exceptions with their stack traces, Go returns wrapped errors, Rust returns `Result`, Haskell `Either`. OCaml returns `result`, bound with `let*`. Arnie returns an optional enum beside the value, and `parseRecord` does the wrapping itself, because there are no generic functions for a `parseField`.

- A record is a line of six fields: `SCR-000123;1080x1920;06:15-22:00;12.50;52.1234,-4.5678;rail` (code, size, hours, floor, position, venue).
- **Setup** writes 100,000 lines, one for each screen of `makePool(100_000, 9)`. It draws from `Rng(10)`, per line: the minutes of the opening time (`15 * below(4)`; closing is on the hour) and `below(10)`, below 3 for a line to be damaged. The floor has 2 decimals, the position 4 (`floor(degrees * 10_000 + 0.5)`). Damage is `below(11)`:

| draw | damage | error |
|---|---|---|
| 0 | only the first `1 + below(5)` fields remain | missing |
| 1 | field `below(6)` is empty | missing |
| 2, 3, 4 | in field `below(6)`, character `below(length)` becomes `#` | malformed; for the venue: unknown |
| 5 | the width is `20_000 + below(10_000)` | out of range |
| 6 | the opening hour is `25 + below(75)` | out of range |
| 7 | closing is `00:00` | out of range |
| 8 | the latitude is `90 + below(10)`, a point, and `1 + below(9999)` in four digits | out of range |
| 9 | the venue is one of `kiosk`, `library`, `museum`, `harbour` (`below(4)`) | unknown |
| 10 | the floor is `0.00` | out of range |

- **Parsing.** `parseRecord` (depth 1) splits at `;` and calls `parseField` (2) per field, in order; the first error ends the record. Below it, with the depth of each call:
  - `required` (3): the text of the field, or missing if there is none or it is empty.
  - `parseCode` (3): `SCR-`, then `parseDigits` (4), `within` 1 to 999,999.
  - `parseSize` (3): cut at `x`; `parseDimension` (4) twice: `parseDigits` (5), `within` 1 to 16,384.
  - `parseHours` (3): cut at `-`; `parseTime` (4) twice: cut at `:`; `parsePart` (5) twice, hours up to 24 and minutes up to 59: `parseDigits` (6), `within` 0 to the limit. Then closing must be `within` opening + 1 to 1440, in minutes.
  - `parseMoney` (3): `parseDecimal` (4) with 2 decimals, `within` 1 to 100,000 cents.
  - `parsePosition` (3): cut at `,`; `parseDegrees` (4) twice: `parseDecimal` (5) with 4 decimals, `within` -90 to 90 and -180 to 180 degrees, in 1/10,000.
  - `parseVenue` (3): the index in the lib's list of venues, or unknown with the text.
  - `parseDecimal` takes off a leading `-`, cuts at `.`, wants exactly its number of decimals, and reads both sides with `parseDigits`. `parseDigits` wants 1 to 9 characters `0` to `9`. `cut` splits at the first separator.
  - A malformed error carries the text given to the function that gave up; an out-of-range error the value and both limits.
- One iteration draws `below(100_000)` from `Rng(i)` and parses 80,000 lines from there, going round at the end.
- Hash, in order: of a good record its nine numbers (id, width, height, opening, closing, floor, latitude, longitude, venue, all integers); of an error its kind (0 missing, 1 malformed, 2 out of range, 3 unknown), its text or value if it has one, and its field (0 to 5). The first 20 errors of a round are also written out in full, as a log would (`line 17: size: 20123 is not between 1 and 16384`), and hashed as text. At the end the number of errors for each kind and field.
