# bin-lz

LZ77 compression in the LZ4 block format, and decompression, of 4 MiB of log text.

- Setup: 5 MiB of log from `Rng(1)`, cut off at exactly 5,242,880 bytes. The time starts at 0 and grows by `below(400)` ms before each line; a line is `2026-10-DDTHH:MM:SS.mmmZ `, with day `5 + time / 86,400,000`, and then what `makeEvent` writes, whose draws are in the order in which they appear in the line.
- One iteration takes the 4 MiB from `Rng(i).below(1_048_577)` on, in 16 blocks of 256 KiB, each on its own: compress, decompress, compare with the original. A difference stops the program.

## Compressing

- A table of 16,384 positions, empty (-1) at the start of a block. At each position the next four bytes, read as a little-endian number, choose the slot `(number * 2654435761 mod 2^32) >>> 18`. The position found there is the candidate, and the current one takes its place.
- The candidate is a match if it is at most 65,535 back and has the same four bytes. It is then made as long as it goes, byte by byte. The search goes on behind the match; positions inside it are not entered. Without a match it goes on at the next byte.
- As the format asks, no match starts in the last 12 bytes or reaches into the last 5.
- A sequence is a token (number of literals in the high four bits, match length - 4 in the low ones), the rest of a number of literals of 15 or more (bytes of 255, then one below 255), the literals, the offset (two bytes, low one first) and the rest of the match length. The last sequence ends after its literals.
- Output grows in a buffer made for the worst case, `length + floor(length / 255) + 16`.

## Decompressing

- The size of the original is known. A match is copied one byte at a time, because it may overlap what it writes. The input is trusted: comparing is the check.

Go and Rust copy literals with `append` and `extend_from_slice`; TypeScript has no cheap copy for a few bytes, so it uses a loop there, as codecs in JavaScript do. Haskell copies them from one vector to the other with `copy`. Arnie's `bytes` can't change: the output grows as a list of integers, one for each byte, and becomes `bytes` at the end.
C# copies literals with `CopyTo`, Java with `System.arraycopy`; both read the four bytes through the little-endian view that their library has.

Hash, per block: its compressed size; when `i % 8 == 7`, every compressed byte and then their number.

## Bun's own library

Bun has no LZ4. `Bun.zstdCompressSync` and `Bun.zstdDecompressSync` take its place, at level 1: the fastest that Bun documents, and like the code above it looks up one hash table and takes the match it finds there. Zstandard then also codes literals and lengths with an entropy coder, so it does more, and its output is a good deal smaller. Same blocks, same round trip, same comparison (`Buffer.equals`); the compressed bytes and sizes, and so the checksum, are its own.
