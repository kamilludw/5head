# bin-huffman

Canonical Huffman coding of byte blocks: count, build the tree, assign codes, encode to bits, decode with a table.

- Setup: four sources of 524,288 bytes each, one after the other from the same `Rng(1)`, each cut off at that size:
  - text: lines `HH:MM SCR-001234 played cmp-017 for 9987 ms`;
  - residuals: `16 * min(15, z) + below(16)` with `z` the leading zeros of `next()` as 32 bits: each group of 16 values is half as common as the one before, so the rarest would get codes of more than 12 bits;
  - hex: random digits `0-9a-f`;
  - mask: runs of `1 + below(50_000)` equal bytes, 0 or 255 (`255 * below(2)`), so some blocks have a single symbol.
- One iteration codes 48 blocks. Each draws from `Rng(i)`: its source (`below(4)`), its size (`32,768 + below(65,537)`) and its offset in the source (`below(524,288 - size)`). It is encoded, decoded and compared with the original; a difference stops the program.

## Code lengths

- Every symbol that occurs is a leaf with its count as weight and its value as order. A binary heap written by hand gives the node with the least weight, then the least order. While there are two, the two least become the children of a new node with the sum of their weights and the next order from 256 on.
- The length of a code is the depth of its leaf; a lone symbol gets length 1. If any length exceeds 12 bits, every count is halved, rounding up, and the tree is built again.
- Codes are canonical: they count up by length, then by symbol, so the lengths are all a decoder needs.

## Format

- 128 bytes with the 256 lengths, four bits each, the even symbol in the high half. Then the codes, first bit in the highest bit; the last byte is filled up with zeros. The number of original bytes is known to the decoder. The output buffer has exactly the right size.
- The decoder has a table of 4,096 entries, indexed by the next 12 bits, with symbol and length in 16 bits. Behind the end it reads zeros.

Hash, per block: the 128 bytes of lengths, then the encoded size; when `i % 8 == 7`, every encoded byte and then their number instead of the size.

## Bun's own library

`Bun.deflateSync` with the strategy `Z_HUFFMAN_ONLY`, and `Bun.inflateSync`. DEFLATE normally looks for repeated strings first; with this strategy that step is left out, and what remains is the same work: count, build a tree, assign canonical codes, write bits, decode with a table. Same blocks, same round trip, same comparison (`Buffer.compare`).

What differs is the format, so the checksum is its own: codes of up to 15 bits, a new set of codes after at most 24,576 bytes, and code lengths that are themselves compressed. There are no 128 bytes of lengths to hash; the hash takes the encoded size of each block, and its bytes when `i % 8 == 7`.
