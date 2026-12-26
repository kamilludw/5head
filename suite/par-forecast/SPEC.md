# par-forecast

Forecasts the next two weeks for every screen, on 4 threads that share one grid of history.

- Setup: `makePool(20,000, 1)`. History is a grid of 32-bit integers, 168 days per screen, day 0 a Monday. Each screen has its own `Rng(id)`: `growth = below(5) - 2`, then per day `floor(weeklyImpressions * WEEKDAYS[day % 7] * (1000 + growth * day) * (80 + below(41)) / 70,000,000)`, with `WEEKDAYS = [95, 100, 100, 105, 120, 110, 70]`.
- One iteration stands on another day: its window is the 112 days from day `i % 56`.
- Model: additive Holt-Winters with a season of 7 days. Start: the level is the mean of days 0 to 6, the trend is the mean of days 7 to 13 minus the level, divided by 7, and the season is each of the first 7 days minus the level. Then for each day from 7 on: `level' = alpha * (value - season) + (1 - alpha) * (level + trend)`, `trend' = 0.02 * (level' - level) + 0.98 * trend`, `season' = gamma * (value - level') + (1 - gamma) * season`.
- Per screen: fit the first 98 days of the window with each of six `(alpha, gamma)` and forecast the other 14; the lowest sum of absolute errors wins, the first one on a tie. Fit the whole window with the winner and forecast the 14 days after it, as `max(0, floor(x + 0.5))`.
- Threads: exactly 4, each with a quarter of the screens in one block. TypeScript keeps 4 workers for the whole run, with history and results in shared memory, and only tells them the start day. Go starts 4 goroutines per iteration, Rust 4 scoped threads, Haskell 4 threads with `forConcurrently_`, which write to shared mutable vectors. Starting the JavaScript workers is part of setup.
- OCaml keeps a `domainslib` pool of 4 domains for the whole run, the main one included, and gives it the four blocks. They write to shared arrays.
- C# runs the four blocks with `Parallel.For`, in which the main thread takes part. Java keeps a pool of 4 threads for the whole run and gives it 4 tasks per iteration.
- Arnie starts 4 threads per iteration with `task.workers`, which calls a function per screen and hands thread `t` every fourth screen from `t` on. A call can only return scalars, so it returns the forecast and the pair by value, and the main thread builds the list of calls and hashes the answers.
- Hash, on the main thread: every forecast, screen by screen, then the winning pair of every screen.

## Bun's own library

The web's `Worker` in place of `node:worker_threads`. It has no `workerData`, so the first message brings the shared arrays. The calculation is the same code.
