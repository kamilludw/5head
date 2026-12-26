# par-pipeline

Three stages on four threads: one parses a play log, two enrich the plays, one adds them up. Batches of 500 plays pass through bounded queues. The plays are objects with strings in them, so JavaScript copies every batch twice on its way; Go and Rust hand over the batch and point at the log. Unlike `par-sort`, the threads run at the same time as each other and have to wait for the slowest stage.

## Input

- Tables: `makePool(5000, 1)` with the hourly impressions of every screen; 400 campaigns `cmp-000` on from `Rng(2)`, each drawing advertiser (`below(10)`), `cpmCents = 200 + below(1800)`, `minShownMs = 2000 + below(6000)`.
- Log: 300,000 lines from `Rng(3)`, in 600 blocks of 500 lines, as text. Per line draw, in this order: `time += below(6)` (from 1,790,000,000), screen (`floor(u * u * 5000)`, `u = float()`), campaign `below(400)`, `shownMs = 1000 + below(14,000)`, status (`failed` if `below(50)` is 0, else `ok`), damage `below(60)`.
- A line is `time|screen|campaign|shownMs|status|signature`. The signature is the lib's hash of screen, campaign (strings), time and shownMs, in eight hexadecimal digits.
- Damage 0: the line is cut to `below(length)` characters. Damage 1: the signature has its lowest bit flipped. Damage 2: the screen is `SCR-999999`, signed as such.

## One iteration

It takes the 240 blocks from `Rng(i).below(361)` on.

1. Parse (1 thread): split a block into lines and a line at `|`. A line is unreadable without exactly six fields, whole numbers for time and `shownMs`, a known status, or eight characters of signature. The rest become plays; `id` is the number of the line in the whole log, from 0. Block `n` of the round goes to enricher `n mod 2`.
2. Enrich (2 threads): compute the signature again; if it differs the play is forged, else if the screen is not in the table it is unknown. The rest get country, venue, advertiser, daypart (`night`, `morning`, `day`, `evening`, six hours each from midnight UTC), `impressions = floor(hourly * shownMs / 60,000)` for the hour of the week, whether they qualify (status `ok` and at least `minShownMs` long), and `revenueCents = floor(impressions * cpmCents / 1000)`, or 0 if they do not qualify.
3. Aggregate (1 thread), in hash maps keyed by string: per `country/venue/daypart` plays, qualified plays, impressions and revenue; per campaign advertiser, plays, revenue, the set of screens, and the last play (latest time, then highest id). It also adds up the numbers of unreadable, forged and unknown lines, which travel with the batches.

Only sums, sets and maxima come out, so the order in which batches arrive does not matter.

## Queues

- One queue of 4 batches in front of each enricher, one of 4 in front of the aggregator that both enrichers share. A sender waits while its queue is full.
- TypeScript: 4 workers for the whole run, joined by message ports. A sender has a credit per free place and spends one with each `postMessage`; the receiver returns it when it takes the batch. For the shared queue each enricher has 2 credits. Every worker builds its own part of the input from the seeds, in setup. The aggregator sends the main thread the number of screens per campaign, not the sets.
- Go starts 4 goroutines per iteration with buffered channels, Rust 4 scoped threads with `sync_channel`. Haskell starts 4 threads with `async`, joined by `TBQueue`s; a sender evaluates a batch before it sends it.
- OCaml starts 4 domains per iteration, joined by the bounded channels of `domainslib`.
- C# starts 4 tasks per iteration, joined by bounded `Channel`s; a task that waits gives its thread back to the pool. Java keeps a pool of 4 threads for the whole run, joined by `ArrayBlockingQueue`s.

Hash, on the main thread: the three counts; then per place, by key, the key and its four numbers; then per campaign, by name, the name, advertiser, plays, revenue, number of screens, and the id and screen of the last play.

## Bun's own library

The web's `Worker`, `MessageChannel` and `MessagePort` in place of those of `node:worker_threads`. A worker's ports come with its first message. The stages are the same code.
