# cli-query

Asks one question of a JSON export: read a file of about 5 MB, join, filter, group, sort, and print a small JSON report.

- `cli-query <file>`. `make-input.ts` writes the input to `out/cli-query/input.json`; it is the same every time.
- Input: `network`, `exportedAt` and 6,000 `screens`. A screen has `code`, `name`, `place` (`country`, `city`, `lat`, `lon`), `venue`, `size` (`width`, `height`), `floorCents`, `weeklyImpressions`, `closedUntil` (a day or null), `tags` and up to 8 `bookings`. A booking has `campaign`, `advertiser`, `status` (`draft`, `confirmed`, `live`, `cancelled`), `from` and `to` (days, `YYYY-MM-DD`, both included), `share` (a fraction of the screen's impressions) and `cpmCents`. The whole document is read into typed records; a wrong type is a failure.
- The question is fixed: what does November 2026 earn between 45° and 62° north and 5° west and 25° east?
- A screen counts if it lies in that box (borders included), is not tagged `dimmed`, has at least 5,000 weekly impressions, and `closedUntil` is null or before 2026-11-01.
- A booking of such a screen counts if its status is `confirmed` or `live`, if it overlaps 2026-11-01 to 2026-11-30, and if `cpmCents` is not below the screen's floor. Days are compared as text. It is worth `impressions = floor(weeklyImpressions * share)` and `revenueCents = floor(impressions * cpmCents / 1000)`.
- Groups, in a hash map keyed by country and venue: screens and bookings that count, impressions, revenue, how many campaigns, the advertisers in alphabetical order, and the three screens with the most revenue (ties by code). A screen without a booking that counts is left out.
- Groups are sorted by revenue descending, then country, then venue; the first 40 are printed.
- Report: JSON, indented by two spaces, keys in this order: `network`, `exportedAt`, `period` (`from`, `to`), `screens`, `bookings`, `revenueCents` (over all groups), `groups` (`country`, `venue`, `screens`, `bookings`, `impressions`, `revenueCents`, `campaigns`, `advertisers`, `top` (`code`, `name`, `city`, `size` as `1080x1920`, `bookings`, `revenueCents`)). All numbers in it are integers.

## Bun's own library

`Bun.file(path).text()` reads the export, `Bun.write` prints. The rest is the same code.
