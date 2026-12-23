# sched-cron

Parse the cron expressions that start reports, creative syncs and screen restarts, and compute when each fires next.

- A **minute** is counted from 1970-01-01 00:00 UTC, a **day** is a day number, 0 = 1970-01-01. Everything is UTC. All calendar arithmetic is written by hand.
- **Expression.** Five fields, separated by one space: minute 0-59, hour 0-23, day of the month 1-31, month 1-12 or `JAN`-`DEC`, weekday 0-7 or `SUN`-`SAT`, where 0 and 7 are both Sunday. Names match in any case.
  - A field is a list of items, separated by commas. An item is `*`, a value or `a-b`, optionally followed by `/step`. `*` stands for the whole range, `a/step` for `a` to the field's maximum.
  - If neither the day of the month nor the weekday starts with `*`, a day matches when either does. Otherwise it must match both.
- **Errors.** The first one found ends the parse. The number of fields comes first, then field by field, item by item: first value, last value, their order, step.
  0. not five fields (reported for field 0)
  1. a value that is neither a number (digits only) nor a name of this field
  2. a value outside the field's range
  3. a range that runs backwards
  4. a step that is not a number, or 0
- **A parsed field** is the sorted list of its values.
- **Next fire** after a minute: the first later minute whose five fields match. Months that do not match are skipped as a whole. The search ends with December of the tenth year after the one it starts in; `30 FEB` never fires.
- One iteration draws 6,000 expressions from `Rng(i)`. Each is written as text, parsed, and if it is valid asked 6 times: from the minute `below(60,000,000)`, the next 5 fires, each after the one before.
- **Drawing a field**: `kind = below(8)`, then `named = below(2) == 0`; values are written as names if `named` and the field has a name for them. A value is `min + below(max - min + 1)`.
  - 0-2: `*`
  - 3: `*/n`, `n = 2 + below(14)`
  - 4: a value, then `/n`, `n = 2 + below(6)`
  - 5-7: `1 + below(3)` items. Each draws `shape = below(4)` and a value; 0 and 1 are that value alone, 2 and 3 draw a second one and give the range from the lower to the higher, 3 adds `/n`, `n = 2 + below(6)`.
- After the five fields: `below(4) == 0` puts the text in lower case; `below(12) == 0` damages it, replacing the character at `below(length)` with the one at `below(8)` of `?x-/,*9 `. The result may still be valid.
- Hash, per expression: the error's number and field, or every fire, and 0 where the search found none (which ends that question).
