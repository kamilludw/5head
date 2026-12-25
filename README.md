# 5head

The same programs written in TypeScript, Go and Rust, to see what `bun compile` is worth. Bun 1.5 can turn TypeScript
into native code ahead of time. Is that close to Go or Rust?

Seven entries do the same work:

| Entry | Runs | Code |
| --- | --- | --- |
| Node | Node 26.15.1 | `ts/` |
| Bun JIT | Bun 1.5.0 | `ts/` |
| `bun compile` | Bun 1.5.0, native code | `ts/` |
| **Bun, own library** | Bun 1.5.0 | `bun/` |
| **`bun compile`, own library** | Bun 1.5.0, native code | `bun/` |
| Go | Go 1.27.5 | `go/` |
| Rust | Rust 1.100.1 | `rust/` |

The two entries in bold use [Bun's own library](#the-two-entries-with-buns-own-library) in place of npm packages and
hand-written code.

There are 88 projects: a prediction market on Postgres, a bidder that calls eight DSPs, servers that hold idle
connections, 20 services on one machine, and 81 programs for inventory, ad serving, scheduling, constraints, dynamic
content, JSON, bytes, memory, algorithms, language features, numbers, npm packages, threads and the command line. Every
runtime must give the same answers. The two entries with Bun's own library may differ where a built-in gives another
valid result; each project's `SPEC.md` says how.

All numbers: [results/apple-m5-dev/RESULTS.md](results/apple-m5-dev/RESULTS.md). To repeat them: [TEST_PLAN.md](TEST_PLAN.md).

## Verdict on `bun compile`

**Close to Go, not to Rust.** Once warm it takes 18% more time than Go and 84% more than Rust. It is faster than Go in
25 of 64 projects, and clearly faster than Rust in three. That makes Bun a serious choice for services and tools you
would otherwise write in Go, if you can live with its size, its memory and its limit on outgoing calls.

Averages of five full runs on one development Mac:

| | Node | Bun JIT | `bun compile` | Bun, own library | `bun compile`, own library | Go | Rust |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Computing, warmed up (64 projects, Rust = 1) | 3.06 | 2.35 | 1.84 | 2.30 | 1.82 | 1.56 | 1 |
| Computing, first round in a fresh process | 5.27 | 4.10 | 1.98 | 3.91 | 1.93 | 1.52 | 1 |
| Peak memory while computing | 15.5 | 8.2 | 5.8 | 8.1 | 5.9 | 2.5 | 1 |
| Work a Bun built-in can do (7 projects) | 2.46 | 2.02 | 1.64 | 0.98 | 0.92 | 1.24 | 1 |
| Prediction market, start to first answer | 49 ms | 10 ms | 4.5 ms | 6.4 ms | 3.9 ms | 4.3 ms | 1.3 ms |
| Prediction market, mixed requests/s on 1 core | 3,355 | 6,920 | 6,574 | 6,481 | 6,535 | 4,261 | 6,155 |
| Prediction market, highest memory | 120 MB | 29 MB | 25 MB | 29 MB | 24 MB | 14 MB | 4.7 MB |
| Bidder, most requests/s on 1 core | 657 | 1,828 | 1,925 | 1,922 | 1,918 | 2,918 | 3,479 |
| Memory per idle WebSocket | 7.8 KB | 1.0 KB | 0.9 KB | 1.0 KB | 0.9 KB | 29 KB | 134 KB |
| 20 different services, after some traffic | 712 MB | 160 MB | 447 MB | 152 MB | 453 MB | 248 MB | 36 MB |
| Prediction market, executable | needs Node | needs Bun | 69 MB | needs Bun | 68 MB | 15 MB | 3.7 MB |

The Mac was busy with other work, so compare the columns and don't take the times and requests per second as they
stand. [What that does to the numbers](#read-the-numbers-with-care).

### What compiling adds over plain Bun

- No warm-up: the first round of work takes less than half the time.
- About 22% less time once warm, and twice the speed on some heavy computing (the simulation endpoint: 2,466 against
  1,205 requests/s).
- One file to ship, and half the start-up time for a real service.

### What compiling does not change

- Anything the built-in server and Postgres client do. On database requests, plain Bun is just as fast.
- The limit of 256 outgoing requests at a time. The bidder stops at about 1,900 requests/s with 40% of its core idle.
  Raising the limit made it fail: Bun keeps 64 connections for reuse, and reopening the rest used up the local ports.

### Where it loses

- Threads that share memory. Sorting takes 84 ms, against 54 in plain Bun, 31 in Go and 17 in Rust. Working on one grid
  takes 110 ms, against 38 in plain Bun and 32 in Go. We don't know why.
- Exact 64-bit integers, which TypeScript only has as `bigint`: 23 times Go's time. Plain Bun and Node are slow too.
- Code generated at run time is interpreted. `ajv` validation takes 41 ms compiled, 21 ms in plain Bun. The same checks
  in plain TypeScript take 5.6 ms compiled.
- Many different programs on one machine, since each carries its own Bun. Sharing one (`--no-compile-runtime`) brings
  447 MB down to 164 MB.
- Rules and recurring schedules take two to three times as long as in Go.

### Which to use

| For | Use |
| --- | --- |
| Web and database services, by a team that writes TypeScript | Bun. Compile it if start-up or heavy computing matters |
| Command-line tools and short jobs in TypeScript | `bun compile` |
| Many idle WebSockets | Bun, compiled or not |
| Calling many other services at once, as a bidder does | Go or Rust, or several Bun processes |
| Several threads on the same data | Go or Rust |
| Tight memory, small images | Rust, then Go |
| The fastest computing | Rust |

Bun itself still calls ahead-of-time compiling experimental. Try it on something that may fail first.

## The two entries with Bun's own library

They cover all 88 projects and pass every check. 35 projects have a version of their own in `bun/`. In the other 53
Bun has no built-in to offer, so these entries run `ts/` again. That also shows how much two runs of the same code
differ.

| Projects | Before | With Bun's own library |
| --- | --- | --- |
| [Prediction market](exchange/bun) | Own route table, `sql.unsafe`, `node:crypto` | `Bun.serve` routes, `Bun.SQL` templates, `Bun.CryptoHasher` |
| [Bidder](servers/bid/bun), [idle connections](servers/push/bun), [small services](servers/tiny/bun) (6 projects) | `Bun.serve` behind an adapter | `Bun.serve` routes, direct streams |
| `npm-markdown` | markdown-it, Handlebars | `Bun.markdown`, `Bun.escapeHTML` |
| `npm-acorn` | acorn, astring | `Bun.Transpiler` |
| `npm-validate`, `npm-zod` | ajv, joi, lodash; Zod | Plain TypeScript, `Map.groupBy` |
| `npm-immer` | Immer, date-fns | Plain TypeScript, `Temporal` |
| `mem-search` | Hand-written index | `bun:sqlite` with FTS5 |
| `ssp-xml`, `sched-cron`, `algo-diff` | Hand-written | `Bun.XML`, `Bun.cron.parse`, `Bun.diff` |
| `bin-sha256`, `bin-lz`, `bin-huffman` | Hand-written | `Bun.CryptoHasher`, `Bun.zstdCompressSync`, `Bun.deflateSync` |
| `bin-protobuf`, `bin-utf8` | Hand-written | `Buffer`, `TextDecoder` |
| `inv-diff`, `dyn-template`, `dyn-raster`, `lang-int64` | Hand-written | `Bun.deepEquals`, `Bun.escapeHTML`, `Bun.hash` |
| `cli-*` (5 projects) | `node:` modules | `Bun.file`, `Bun.argv`, `Bun.stdout`, `Bun.Glob` |
| `par-*` (5 projects) | `node:worker_threads` | `Worker` |

A built-in stays even where it turns out slower. Nine of these projects spend most of their time in native code, so the
report keeps them out of the overall average.

### What it is worth

- **Nothing on average.** Over the 64 ordinary projects, compiled code takes 1.82 times Rust's time instead of 1.84.
- **A lot where a built-in does the whole job.** Compiled, hashing, compression and text comparison become 3.5 to 8
  times faster. The seven such projects together take slightly less time than Rust, whose versions stay hand-written.
  The work runs inside Bun, so compiling barely matters.
- **A lot where it replaces a package.** The five `npm-*` projects take a fifth to a sixth of the time compiled, and
  about a third in plain Bun.
- **The web server.** Bun's own routes answer 40 to 47% more health checks. Requests that reach the database
  don't change.
- **Not every built-in is fast.** Against compiled hand-written code, `Bun.cron.parse` takes 4 times as long, full-text
  search in SQLite 3 times, `Bun.deepEquals` 1.2 times and `Bun.XML` 1.1 times.
- **Nor a drop-in.** `Bun.cron.parse` gave other times for 2,647 of 20,000 schedules, and `Bun.markdown` keeps
  `javascript:` links, so its output needs cleaning before it goes on a page.

## Read the numbers with care

- **Libraries count as much as languages.** Every project uses the usual library with default settings. Bun beats Rust
  on database requests because its client sends several requests' queries down one connection, while the Rust and Go
  pools lend a connection to one request at a time. With as many connections as clients, its lead in a short test fell
  from 26% to 10%. Rust's 134 KB per WebSocket is probably its library's default buffer.
- **A busy Mac.** Other programs kept about 9 of its 10 cores busy during all five runs, which made computing about 1.6
  times slower. The ratios held: on the 27 projects also measured in
  [an earlier, faster run](results/apple-m5-dev/first-38), `bun compile` takes 1.61 times Rust's time instead of 1.55,
  and Go 1.35 instead of 1.36.
- **Overall averages are steady, single projects less so.** From run to run, `bun compile` stayed between 1.81 and 1.86
  times Rust's time. The 53 projects that the own-library entries run unchanged came out 2.8% apart in the median and
  15% at most, so read nothing into a difference of 15% in one project.
- **The bidder's maximum flatters Bun.** Its limit on outgoing requests holds it back, not the processor, so a busy Mac
  hardly slows it. Go and Rust use their whole core and did 5,210 and 7,599 requests/s in the earlier run, against
  1,969 for `bun compile`.
- **Node could not keep up with the bidder's 500 requests/s.** In 14 of 15 repetitions it was so late that it began to
  skip DSPs. Those don't count, so its figures for healthy DSPs come from a single repetition. The others had this
  happen at most twice.
- **One kind of machine.** Linux on ARM in Docker on an Apple M5. A server with an x86 processor may rank them
  differently.
- **Rust loses `num-nbody`** (64 ms against 11 compiled and 17 in Go). The compiler stores and reloads the speeds for
  every pair of bodies. A trial version with local variables was as fast as compiled TypeScript, but the code stays as
  specified.
- **Go does badly in `lang-regex`**: 298 ms, against 14 in Rust and 5.4 for `bun compile`.
- **The four-core prediction market is not at full load.** Bun, Go and Rust used 1.5 to 1.8 of 4 cores on mixed
  requests.
- **Postgres runs in memory without fsync**, so that the disk isn't what we measure.

## Rules

- Same algorithms, same SQL, same number of round trips. No unsafe code, SIMD or tuning for one runtime.
- Default compiler settings, latest stable versions.
- No project is changed because a runtime does badly in it.
- Results count only if all runtimes produce the same checksums (`./check.sh`), and the services pass the same tests.
- On an idle machine, a measurement is repeated if other programs kept it busy meanwhile. On the busy development Mac,
  the whole set ran five times instead, and nothing was repeated.

## Layout

| Path | What |
| --- | --- |
| `exchange/` | The prediction market, with its tests |
| `servers/` | Bidder, idle connections and the small services |
| `suite/` | The other 81 projects. `CONTRACT.md` holds the rules they follow |
| `bench/` | Load generator, benchmark runner and report |
| `dashboard/` | Source of the dashboard page |
| `results/<machine>/` | Raw results and `RESULTS.md` |
