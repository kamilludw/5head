# 5head

The same programs written in TypeScript, Go and Rust, to see what `bun compile` is worth. Bun 1.5 can turn TypeScript
into native code ahead of time. Is that close to Go or Rust?

Seven entries do the same work:

| Entry | Runs | Code | Benchmarked |
| --- | --- | --- | --- |
| Node | Node 26.15.1 | `ts/` | first 38 projects |
| Bun JIT | Bun 1.5.0 | `ts/` | first 38 projects |
| `bun compile` | Bun 1.5.0, native code | `ts/` | first 38 projects |
| **Bun, own library** | Bun 1.5.0 | `bun/` | not yet |
| **`bun compile`, own library** | Bun 1.5.0, native code | `bun/` | not yet |
| Go | Go 1.27.5 | `go/` | first 38 projects |
| Rust | Rust 1.100.1 | `rust/` | first 38 projects |

The two entries in bold use [Bun's own library](#the-two-entries-with-buns-own-library) in place of npm packages and
hand-written code.

There are 88 projects: a prediction market on Postgres, a bidder that calls eight DSPs, servers that hold idle
connections, 20 services on one machine, and 81 programs for inventory, ad serving, scheduling, constraints, dynamic
content, JSON, bytes, memory, algorithms, language features, numbers, npm packages, threads and the command line. Every
runtime must give the same answers. The two entries with Bun's own library may differ where a built-in gives another
valid result; each project's `SPEC.md` says how.

All numbers: [results/apple-m5-dev/RESULTS.md](results/apple-m5-dev/RESULTS.md). To repeat them: [TEST_PLAN.md](TEST_PLAN.md).

## Verdict on `bun compile`

**Close to Go, not to Rust.** It makes Bun a serious choice for services and tools you would otherwise write in Go, if
you can live with its size, its memory and its limit on outgoing calls.

**These numbers are from the first 38 projects**, on one development Mac, without the two entries that use Bun's own
library. A run of all 88 with all seven entries on an idle Mac is still to come.

| | Node | Bun JIT | `bun compile` | Go | Rust |
| --- | ---: | ---: | ---: | ---: | ---: |
| Computing, warmed up (27 projects, Rust = 1) | 2.59 | 2.00 | 1.55 | 1.36 | 1 |
| Computing, first round in a fresh process | 4.90 | 3.81 | 1.76 | 1.35 | 1 |
| Peak memory while computing | 14.3 | 8.0 | 5.6 | 2.3 | 1 |
| Prediction market, start to first answer | 30 ms | 5.5 ms | 2.8 ms | 2.6 ms | 0.9 ms |
| Prediction market, mixed requests/s on 1 core | 6,586 | 12,395 | 12,226 | 8,671 | 10,725 |
| Prediction market, highest memory | 120 MB | 35 MB | 29 MB | 13 MB | 4.5 MB |
| Bidder, most requests/s on 1 core | 1,339 | 1,947 | 1,969 | 5,210 | 7,599 |
| Memory per idle WebSocket | 7.5 KB | 0.9 KB | 0.9 KB | 29 KB | 134 KB |
| 20 different services, after some traffic | 720 MB | 164 MB | 441 MB | 244 MB | 36 MB |
| Prediction market, executable | needs Node | needs Bun | 69 MB | 15 MB | 3.7 MB |

### What compiling adds over plain Bun

- No warm-up: the first round of work takes less than half the time.
- About 22% less time once warm, and twice the speed on some heavy computing (the simulation endpoint: 3,456 against
  1,617 requests/s).
- One file to ship, and half the start-up time for a real service.

### What compiling does not change

- Anything the built-in server and Postgres client do. On database requests, plain Bun is just as fast.
- The limit of 256 outgoing requests at a time. The bidder stops at about 2,000 requests/s with more than half its core
  idle. Raising the limit made it fail: Bun keeps 64 connections for reuse, and reopening the rest used up the local ports.

### Where it loses

- Code generated at run time is interpreted. `ajv` validation takes 24 ms compiled, 13 ms in plain Bun.
- Sorting over several threads: 48 ms, against 31 in plain Bun, 16 in Go and 5.5 in Rust. We don't know why.
- Many different programs on one machine, since each carries its own Bun. Sharing one (`--no-compile-runtime`) brings
  441 MB down to 158 MB.
- Rules and recurring schedules take two to three times as long as in Go.

### Which to use

| For | Use |
| --- | --- |
| Web and database services, by a team that writes TypeScript | Bun. Compile it if start-up or heavy computing matters |
| Command-line tools and short jobs in TypeScript | `bun compile` |
| Many idle WebSockets | Bun, compiled or not |
| Calling many other services at once, as a bidder does | Go or Rust, or several Bun processes |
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

## Read the numbers with care

- **Libraries count as much as languages.** Every project uses the usual library with default settings. Bun beats Rust
  on database requests because its client sends several requests' queries down one connection, while the Rust and Go
  pools lend a connection to one request at a time. With as many connections as clients, its lead in a short test fell
  from 26% to 10%. Rust's 134 KB per WebSocket is probably its library's default buffer.
- **One machine.** Linux on ARM in Docker on an Apple M5 that was also used for other work. Computing results repeated
  within 8%, the prediction market on one core within 11%. A server with an x86 processor may rank them differently.
- **Rust loses `num-nbody`** (46 ms against 8 compiled and 11 in Go). The compiler stores and reloads the speeds for
  every pair of bodies. A trial version with local variables took about 8 ms, but the code stays as specified.
- **The four-core prediction market is not at full load.** Bun, Go and Rust used about 2 to 2.4 of 4 cores on mixed
  requests.
- **Postgres runs in memory without fsync**, so that the disk isn't what we measure.

## Rules

- Same algorithms, same SQL, same number of round trips. No unsafe code, SIMD or tuning for one runtime.
- Default compiler settings, latest stable versions.
- No project is changed because a runtime does badly in it.
- Results count only if all runtimes produce the same checksums (`./check.sh`), and the services pass the same tests.
- A measurement is repeated if other programs kept the machine busy meanwhile.

## Layout

| Path | What |
| --- | --- |
| `exchange/` | The prediction market, with its tests |
| `servers/` | Bidder, idle connections and the small services |
| `suite/` | The other 81 projects. `CONTRACT.md` holds the rules they follow |
| `bench/` | Load generator, benchmark runner and report |
| `dashboard/` | Source of the dashboard page |
| `results/<machine>/` | Raw results and `RESULTS.md` |
