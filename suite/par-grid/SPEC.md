# par-grid

How the heat of the screens spreads through a wall: diffusion on a grid of doubles in shared memory, on 4 threads that wait for each other after every step.

- **Grid.** 1,024 rows of 1,280 cells, row by row in one array. There are two of them: a step reads one and writes the other, then they change places.
- Setup: the conductivity of each cell, row by row from `Rng(1)`, `0.05 + 0.2 * float()`. It never changes.
- One iteration draws 64 plates from `Rng(i)`: left column `below(1200)`, top row `below(944)`, width `20 + below(60)`, height `20 + below(60)`, temperature `40 + 50 * float()`. Every cell starts at 20, or at the temperature of the last plate that covers it.
- **Step**, 40 per iteration. A cell on the edge of the grid keeps its temperature. Any other becomes `heat + conductivity * (neighbours - 4 * heat)`, `neighbours` being `above + below + left + right`, added in this order.
- After the last step the cells of each row are summed from left to right.
- **Threads**: exactly 4, each with a quarter of the rows in one block, for the start, every step and the sums. Between two of these phases all wait for the slowest.
  - TypeScript keeps 4 workers for the whole run; grids, conductivity and sums are in shared memory. They wait at a barrier of their own, made with `Atomics.wait` and `Atomics.notify`; the main thread only sends the plates and gets an answer when the sums are done. Starting the workers is part of setup.
  - Go starts 4 goroutines per phase and waits for them with a `sync.WaitGroup`.
  - Rust starts 4 scoped threads per phase, because safe Rust lends each thread its rows of the grid (`chunks_mut`) for one phase only, and they are other rows of other grids in the next. So Rust pays for 168 thread starts per iteration.
  - OCaml keeps a `domainslib` pool of 4 domains for the whole run, the main one included, and gives it the four blocks of each phase.
  - C# runs each phase with `Parallel.For` over the four blocks, in which the main thread takes part. Java keeps a pool of 4 threads for the whole run and gives it 4 tasks per phase.
  - Arnie starts 4 threads per phase with `task.workers`, which calls a function per item and hands thread `t` every fourth item from `t` on, not a block. All threads read the same grid, but a call can only return scalars: a call works on 16 cells of a row and returns them by value, and the main thread joins the strips to the next grid. For the sums an item is a row.
- Hash, on the main thread: the exact sum of every row, then the exact temperature of every 101st cell, from cell 0.

## Bun's own library

The web's `Worker` in place of `node:worker_threads`. It has no `workerData`, so the first message brings the shared grids. The rest is the same code.
