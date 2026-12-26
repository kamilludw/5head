# bin-protobuf

The protobuf wire format (proto3) by hand: bid requests are encoded to bytes and decoded again.

```proto
message Request {                         message Spot {
  string id = 1;                            uint64 id = 1;
  uint64 received_us = 2;                   double floor = 2;
  bool test = 3;                            double impressions = 3;
  Screen screen = 4;                        repeated uint64 durations_ms = 4;
  repeated Spot spots = 5;                  repeated Deal deals = 5;
  repeated uint64 blocked_categories = 6; }
  repeated string blocked_domains = 7;
}

message Screen {                          message Deal {
  string code = 1;                          string id = 1;
  string place = 2;                         double price = 2;
  sint64 lat_micro = 3;                     sint64 balance_micros = 3;
  sint64 lon_micro = 4;                   }
  uint64 width = 5;
  uint64 height = 6;
  bytes token = 7;
}
```

- The writer is newer than the reader: behind the request it adds `uint64 session = 16`, `fixed32 shard = 17` and `string origin = 18`, which the reader skips.
- Setup: 2,048 requests for the screens of `makePool(2048, 1)`, the draws from `Rng(1)` in the order of `makeRequest`. Integers stay below 2^53. Places are not only ASCII.
- One iteration draws `start = Rng(i).below(2048)` and handles 16,000 requests, number `(start + k) % 2048` received at `NOW_US + 60_000_000 * i + 1000 * k`. Each is encoded into a new buffer. When `k % 32 == 31`, the byte at `below(size)` is then replaced with `below(256)`. Then it is decoded into a new request.

## Writing

- Fields go in the order of their numbers. Zero, false, empty and an empty list are left out; the screen and the elements of a list are always written. Lists of numbers are packed.
- A varint has seven bits per byte, low ones first. `sint64` is zigzag: `2n`, or `-2n - 1` below zero. TypeScript splits off by division what is above 31 bits. Doubles are eight bytes, low one first.
- For the length of anything nested one byte is kept free. If the length needs more, the content moves up. The buffer starts at 512 bytes and grows as needed.
- TypeScript turns UTF-16 into UTF-8 and back by hand. In Go and Rust strings are UTF-8 already: they are copied, and checked on reading with the standard library.
  Haskell does the same with `Text`; its buffer is an unboxed vector, so that every text passes through a `ByteString`, byte by byte.
  C# and Java hold UTF-16 too, but have the standard library convert and check it.
  Arnie's `bytes` can't change: a message is a list of small pieces that are joined at its end, and doubles are taken apart by arithmetic.

## Reading

- Fields come in any order; the last one wins, lists grow. A field with an unknown number or another wire type is skipped.
- The first fault ends it: 1 `truncated` (a value or a length reaches past the end of its message), 2 `varint` (more than eight bytes, or 2^53 and more), 3 `tag` (field number 0, or a wire type to skip that is not 0, 1, 2 or 5), 4 `text` (not valid UTF-8), 5 `double` (not finite).

Hash, per request: the encoded size, the fault or 0, and without a fault what was decoded, in the order of `hashRequest`: numbers (those that need more than 32 bits as doubles) and the number of elements in each list; when `i % 8 == 7` also all strings and bytes.

## Bun's own library

The writer and the reader work on a `Buffer`: `writeDoubleLE`, `writeUInt32LE` and `readDoubleLE` for the fixed sizes, `write` for text into UTF-8, and a `TextDecoder` with `fatal` for text out of it, whose error becomes the fault `text`. Bun has nothing for varints, tags or messages, so all of that stays. Same bytes, same faults.
