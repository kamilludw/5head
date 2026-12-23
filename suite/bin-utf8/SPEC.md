# bin-utf8

UTF-8 by hand on byte arrays: validate and decode damaged text, count kinds of code points, write UTF-16 and turn that into UTF-8 again.

- Setup: at least 12,000,000 bytes from `Rng(1)`: runs of code points until the size is reached. A run draws its kind (`below(20)`), its length, then each code point:
  - 0 to 11: `4 + below(12)` of `0x20 + below(95)`
  - 12 to 15: `1 + below(4)` of `0x80 + below(0x780)`
  - 16 to 18: `1 + below(6)` of `0x800 + below(0xf000)`, plus `0x800` from `0xd800` on, which skips the surrogates
  - 19: `1 + below(3)` of `0x10000 + below(0x100000)`
- After a run, if `below(8)` is 0, comes one damaged sequence, so about 2% of all sequences are. With `c` for `0x80 + below(64)`, drawn anew each time, `below(8)` picks: 0 `c`; 1 `e1 c`; 2 `f1 c c`; 3 `c0 c`; 4 `e0`, `0x80 + below(32)`, `c`; 5 `ed`, `0xa0 + below(32)`, `c`; 6 `f4`, `0x90 + below(48)`, `c`, `c`; 7 `0xf5 + below(11)`. These are a stray continuation byte, two that end too early, two overlong forms, a surrogate, a value beyond `10ffff` and a byte that never occurs.
- One iteration takes 4,000,000 bytes from `Rng(i).below(8,000,001)` on. The cut may fall inside a sequence.
  1. Decode into an array of code points. Bad input becomes U+FFFD, one for each maximal subpart, as in browsers: a lead byte with the continuation bytes that could still follow it is replaced as a whole, and decoding goes on with the byte that did not fit. The second byte must be in `a0..bf` after `e0`, `80..9f` after `ed`, `90..bf` after `f0` and `80..8f` after `f4`; other continuation bytes in `80..bf`; lead bytes are `c2..f4`. The replacements are counted.
  2. Count the code points per class, the first that fits: space, digit, ASCII upper case, ASCII lower case, other ASCII, below `0x100`, below `0x800`, U+FFFD, private use (`e000..f8ff`), below `0x10000`, the rest.
  3. Write the code points as UTF-16, little-endian, with surrogate pairs.
  4. Read that back and write it as UTF-8. It is well-formed, so a unit in `d800..dbff` always has its partner.
- Every array is allocated once, for the longest result there could be: a code point per byte, 4 bytes per code point, 3 bytes per UTF-16 unit.
- Hash: the number of replacements, the 11 counts, the number of UTF-16 bytes, then the UTF-8 text: its number of bytes; when `i % 8 == 7`, every byte and then their number.

## Bun's own library

1. A `TextDecoder` turns the bytes into a string. It replaces bad input by the same rule. With `ignoreBOM`, or it would drop a U+FEFF at the start.
2. The classes are counted over the code points of the string, by the same function.
3. `Buffer.from(text, 'utf16le')`.
4. `toString('utf16le')`, and `Buffer.from` that string as UTF-8.

The decoder does not say how many sequences it replaced. That is the number of U+FFFD in the string less those that were in the input already, which `Buffer.indexOf` finds. Same results.
