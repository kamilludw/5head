# lang-int64

Unsigned 64-bit integers, wrapping at 2^64: a generator, two hashes over bytes, and ids packed into one word. TypeScript uses `bigint`, cut to 64 bits with `BigInt.asUintN` after every operation that can leave them. OCaml uses `Int64`, a boxed value wherever it is kept in an array or a record. Arnie's `int` is signed and stops at an overflow, so it adds and multiplies by halves of 32 bits.

- **splitmix64.** `state += 0x9e3779b97f4a7c15`; `z = state`; `z = (z xor (z >> 30)) * 0xbf58476d1ce4e5b9`; `z = (z xor (z >> 27)) * 0x94d049bb133111eb`; the number is `z xor (z >> 31)`.
- **xxHash64** with a seed, as published: 32-byte stripes in four lanes, then the rest by 8, 4 and 1 bytes, then the avalanche. Words are read little-endian.
- **FNV-1a**, 64 bits: from `0xcbf29ce484222325`, per byte xor, then times `0x100000001b3`.
- **Ids.** From the top: 42 bits of milliseconds, 10 bits of node, 12 bits of sequence. A node that is asked for an id at a later millisecond than its last takes that and sequence 0. If the clock stands still or went back it stays at its last millisecond and counts the sequence up; after 4095 it moves to the next millisecond by itself.
- One iteration takes all its numbers (`next`) from one splitmix64 with state `i`.
  1. Fill a buffer of 512 KiB with 65,536 numbers, little-endian.
  2. 8,000 blocks: from `word = next`, the length is `word % 256` and the start `(word >> 32) % (524,288 - 256)`. Each block is hashed with xxHash64, seeded with the digest before it (the first with 0). Every digest goes into the hash.
  3. 160,000 keys: from `word = next`, the length is `8 + word % 24`, the start as above. FNV-1a of each key; its top 6 bits choose one of 64 buckets to count it in, and all are added up in 64 bits.
  4. 500,000 ids from 4 nodes that share a clock, which starts at 1,700,000,000,000. From `word = next`: if its top 13 bits are 0, the clock moves by -2, 1, 2 or 3 (chosen by bits 2 and 3); then node `word & 3` makes an id. All ids are sorted, and folded with `fold = (fold xor id) * 0x100000001b3` from 0. Unpacked again, they give for each node the number of milliseconds it used (ids with sequence 0) and its highest sequence.
- Hash, in order: the digests; the 64 bucket counts, the sum of the keys' hashes; the fold; per node milliseconds and highest sequence. A 64-bit number is hashed as its high, then its low 32 bits.

## Bun's own library

`Bun.hash.xxHash64`, which takes the digest before as its seed, a `bigint`. Bun has no FNV-1a and no splitmix64, so the rest is the same code. Same results.
