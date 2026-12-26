# mem-cache

A read-through cache of audience profiles: least recently used goes first, and entries expire. The heap stays large while entries come and go, so garbage collectors have to trace and collect all the time.

- Cache: at most 400,000 entries in a hash map from integer key to entry, plus a doubly linked list through the entries in order of last use. TypeScript and Go link objects; C# has a `Dictionary` of `LinkedList` nodes; a Java `LinkedHashMap` in access order is both in one; Rust keeps the entries in a vector, links them by index and reuses free slots. Haskell has an `IntMap` of entries and, in place of the list, a second one from the time of last use to the key. OCaml links the entries themselves. Arnie links slots by index in lists of integers, with a hash table by hand, because its own maps only have text keys.
- A profile is `segments` (a list of 2 to 5 integers), `bidCents` and `seenAt`.
- `get(key, now)`: a miss if the key is absent, or if the entry has `expiresAt <= now`, in which case it is removed and counted as expired. A hit makes it the newest.
- `put(key, profile, expiresAt)`: replaces or inserts, and makes it the newest. If the cache is over capacity, the oldest entry goes and counts as evicted.
- `sweep(now, limit)`: looks at the `limit` oldest entries and removes those that have expired, counting them.
- The clock `now` starts at 0 and goes up by 1 before every operation, over all iterations. A key is `floor(u * u * 1,000,000)` with `u = float()`. A new profile draws `below(4) + 2` segments of `below(5000)` each, then `bidCents = below(2000)`; `seenAt = now`. It expires at `now + 50,000 + below(1,000,000)`, drawn after the profile.
- Setup: 600,000 puts from `Rng(1)`: key, profile, expiry.
- One iteration: 100,000 operations from `Rng(i + 100)`. Each draws a key, then `below(20)`: 0 to 13 is a get, followed by a put of a new profile if it missed; 14 to 18 is a put of a new profile; 19 is a delete. After every 10,000 operations, `sweep(now, 5000)`.
- Hash: for every hit `bidCents`, `seenAt` and each segment; at the end of the iteration the number of entries, the running totals of hits, misses, expired and evicted, and the keys of the 1,000 newest entries in order.
