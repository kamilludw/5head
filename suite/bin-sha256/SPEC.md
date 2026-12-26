# bin-sha256

SHA-256 (FIPS 180-4) and HMAC-SHA-256 (RFC 2104) by hand: 32-bit integer arithmetic over byte arrays. No crypto library, no hardware instructions. Words are put together from bytes with shifts; a rotation is what the language offers (`rotate_right`, `bits.RotateLeft32`, two shifts in TypeScript).
In Haskell it is `rotateR`, and the state of a hasher is immutable: only the message schedule is a mutable vector in `ST`. Arnie only has a 64-bit `int.rotateLeft`, so a word goes into both halves first; its schedule is a list of integers.
C# has `BitOperations.RotateRight` and Java `Integer.rotateRight`; a hasher there makes the message schedule once, as an array of its own.

- Setup: `data`, 1,048,576 bytes, each the top 8 bits of `next()` from `Rng(1)`.
- A hasher takes a message in pieces. Whole blocks of 64 bytes are compressed where they lie; only what does not fill a block is copied into the hasher. At the end come the byte 0x80, zeros and the length in bits.
- HMAC: a key of more than 64 bytes is hashed first, then the key is filled up with zeros to 64 bytes. The result is `H(key ^ 0x5c.. | H(key ^ 0x36.. | message))`, with key block and message as two pieces.
- One iteration makes 2,000 digests of slices of `data`. Each draws from `Rng(i)`: the size class `c = below(4)`, the length `below(LIMITS[c])` with limits 64, 512, 4096 and 16,384, the offset `below(1_048_576 - length)`, and whether it is signed (`below(2) == 1`). A signed one also draws its key: length `1 + below(100)`, then offset `below(1_048_576 - length)`; its result is the HMAC, otherwise the plain digest.
- Hash: the 32 bytes of every digest.

## Bun's own library

`Bun.CryptoHasher` in place of the hasher: its static `hash` for a plain digest, an instance made with the key for the HMAC. Same digests. It is BoringSSL's code, which uses the processor's SHA instructions.
