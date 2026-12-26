# lang-iterators

Lazy chains: 400 queries, each of three chains of small stages. Every stage handles one element at a time; none collects its input, except that `chunk` gathers one chunk.

- Stages, each a generic function of its own: `range(from, to)` (`to` exclusive), `map`, `filter`, `flatMap`, `zip` (ends with the shorter side), `takeWhile`, `chunk(size)` (the last may be shorter) and `reduce`. TypeScript writes them as generators, Go as `iter.Seq` functions with `iter.Pull` for the second side of `zip`. Rust has them as adaptors, except for `chunk`. OCaml has them in `Seq`, except for `range` and `chunk`. C# has them all in LINQ; Java has them in streams and gatherers, except for `zip`, a gatherer that takes the second side from an iterator.
- `mix(seed, n)` is a 32-bit scrambler: `h = (n xor seed) * 0x9e3779b1`, then `h xor (h >> 15)`.
- One iteration draws from `Rng(i)`, per query: `seed` (`next()`), `first` (`below(1_000_000)`), `size` (`8 + below(17)`), `end` (`50_000 + below(100_000)`).
  1. **Blocks of audience.** `range(first, first + 4000)`, map to `mix(seed, n)`, keep those with `h % 10 < 7`, map to `h % 1000`, chunk by `size`, map each chunk to its sum, reduce: `total * 31 + sum` in 32 bits, from 0.
  2. **Opening hours.** `range(0, 250)` of screens, flat map to the hours `range(5 + screen % 4, 20 + screen % 5)`, each mapped to `mix(seed, screen * 24 + hour) % 500`, keep those of at least 50, reduce to their sum.
  3. **Bids until the end of a window.** Times are `range(0, 1_000_000)` mapped to `n * 50 + mix(seed, n) % 50`, which only grows, taken while less than `end`. Bids are `range(first, first + 1_000_000)` mapped to `100 + mix(seed, n) % 900`. Zip times with bids, keep the pairs with `(time + bid) % 3 != 0`, reduce: `total * 31 + (time xor bid)` in 32 bits, from 0.
- Hash, per query: the three results.
