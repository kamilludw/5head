# cli-validate

Reads a campaign config and prints what is wrong with it. The work is tiny on purpose: this measures how long a process takes to start, read a file and stop.

- `cli-validate <file>`. The input is `input.json`, about 10 KB, with a dozen mistakes in it. The exit code is 0 whatever it finds.
- The JSON is read into generic values, not into a typed structure, because the program has to report wrong types as well, all of them at once.
- Config: `version` (must be 1), `currency` (one of six), `creatives`, `campaigns`. A property that is not listed here is a warning.
- Creative: `id`, `width` and `height` (1 to 7680), `seconds` (5 to 60).
- Campaign: `id`, `advertiser` (not empty), `start` and `end` (real dates, `YYYY-MM-DD`, end not before start), `budgetCents` (at least 1), `dailyCapCents` (1 up to the budget), `maxCpmCents` (50 to 10,000), `countries` and `venues` (known codes, none twice, at least one), `hours` (`from` 0 to 23, `to` up to 24 and after `from`), `creatives` (existing ids, none twice, at least one).
- An id is made of lower-case letters, digits and hyphens, and occurs once in its list.
- Warnings: a daily cap that keeps the campaign from spending its budget within its dates; a creative that no campaign uses.
- Every finding has a path such as `campaigns[3].start`. The report lists errors, then warnings, each sorted by path, then message; then a table of the campaigns in the order of the file, where a campaign is `ok` if it has no errors; then how many are `ok` and their total budget.

## Bun's own library

`Bun.file(path).json()` reads and parses in one call, `Bun.write` prints.
