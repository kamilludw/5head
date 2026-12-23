# cli-log

Summarises one day of play logs: read an 11 MB file, parse every line, group, sort, print.

- `cli-log <file>`. `make-input.ts` writes the input, 200,000 lines, to `out/cli-log/input.log`; it is the same every time.
- A line has six fields with one space between them: `2026-10-05T14:03:22.123Z SCR-000123 cmp-017 9987 143 ok`: time, screen, campaign, milliseconds shown, milliseconds to load, status (`ok`, `failed` or `skipped`). About one line in 200 is damaged.
- A line counts as unreadable if it does not have exactly six fields, if the time is not 24 characters or its hour (characters 11 and 12) is not a number below 24, if a duration is not a whole number, or if the status is unknown.
- Hash maps keyed by string hold, per screen, plays, failures and time shown; per campaign, plays, time shown and the set of screens. An array holds plays per hour, another every load time.
- Percentiles of the load time are by nearest rank: position `ceil(p * n / 100)` in the sorted list.
- Report: totals, load times, plays per hour with a bar (longest 40 characters, rounded down), the ten screens and the ten campaigns with the most time shown, and the ten screens with the highest share of failures among those with at least 100 plays. Ties go to the lower name. Percentages have one decimal, rounded half up in integer arithmetic.

## Bun's own library

`Bun.file(path).text()` reads the log, `Bun.write` prints. Parsing and grouping are the same code.
