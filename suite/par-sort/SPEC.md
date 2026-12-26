# par-sort

Sorts and aggregates play records on 4 threads, then merges the parts. The records are objects with strings in them, so JavaScript has to copy them to its workers and back; Go and Rust threads just point at the ones in memory. That difference is what this project shows.

- Setup: 240,000 records from `Rng(1)`. Each draws, in this order: `screen` (`SCR-` and `below(20,000)`, six digits), `campaign` (`cmp-` and `floor(u * u * 500)`, three digits, `u = float()`), `priceCents = 50 + below(2000)`, `impressions = 1 + below(400)`, `playedAt = 1,790,000,000 + below(604,800)`. `id` counts from 1.
- One iteration takes the 160,000 records from `Rng(i).below(80,001)` on and cuts them into 4 blocks of 40,000, one per thread.
- A thread sorts its block by price descending, then `playedAt`, then `id`, and sums plays, impressions and revenue (`priceCents`) per campaign in a hash map. It hands back both.
- The main thread merges the four sorted blocks, taking the first of the four heads by the same order each time, and adds up the four maps.
- Threads: exactly 4. TypeScript keeps 4 workers for the whole run and sends blocks and results with `postMessage`, which makes a structured clone. Go starts 4 goroutines per iteration, Rust 4 scoped threads; both sort references to the records. So does Haskell, on 4 threads with `forConcurrently`, each of which evaluates its answer. Starting the JavaScript workers is part of setup.
- OCaml keeps a `domainslib` pool of 4 domains for the whole run, the main one included, and gives it 4 tasks per iteration. They sort references.
- C# starts 4 tasks per iteration on its thread pool. Java keeps a pool of 4 threads for the whole run and gives it 4 tasks per iteration. Both sort references.
- Hash, on the main thread: the id of every record in merged order, the screen and campaign of the first 1,000, then name, plays, impressions and revenue per campaign, by name.

## Bun's own library

The web's `Worker` in place of `node:worker_threads`. The rest is the same code.
