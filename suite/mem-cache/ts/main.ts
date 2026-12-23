import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const CAPACITY = 400_000
const KEYS = 1_000_000

type Profile = {
  segments: number[]
  bidCents: number
  seenAt: number
}

class Entry {
  readonly key: number
  value: Profile
  expiresAt: number
  newer: Entry | null = null
  older: Entry | null = null

  constructor(key: number, value: Profile, expiresAt: number) {
    this.key = key
    this.value = value
    this.expiresAt = expiresAt
  }
}

class Cache {
  hits = 0
  misses = 0
  expired = 0
  evicted = 0
  private readonly capacity: number
  private readonly entries = new Map<number, Entry>()
  private newest: Entry | null = null
  private oldest: Entry | null = null

  constructor(capacity: number) {
    this.capacity = capacity
  }

  get size(): number {
    return this.entries.size
  }

  get(key: number, now: number): Profile | undefined {
    const entry = this.entries.get(key)
    if (entry === undefined) {
      this.misses++
      return undefined
    }
    if (entry.expiresAt <= now) {
      this.remove(entry)
      this.expired++
      this.misses++
      return undefined
    }
    this.hits++
    this.unlink(entry)
    this.linkNewest(entry)
    return entry.value
  }

  put(key: number, value: Profile, expiresAt: number): void {
    const existing = this.entries.get(key)
    if (existing !== undefined) {
      existing.value = value
      existing.expiresAt = expiresAt
      this.unlink(existing)
      this.linkNewest(existing)
      return
    }
    const entry = new Entry(key, value, expiresAt)
    this.entries.set(key, entry)
    this.linkNewest(entry)
    if (this.entries.size > this.capacity && this.oldest !== null) {
      this.remove(this.oldest)
      this.evicted++
    }
  }

  delete(key: number): void {
    const entry = this.entries.get(key)
    if (entry !== undefined) this.remove(entry)
  }

  /** Removes what has expired among the `limit` oldest entries. */
  sweep(now: number, limit: number): void {
    let entry = this.oldest
    for (let i = 0; i < limit && entry !== null; i++) {
      const next = entry.newer
      if (entry.expiresAt <= now) {
        this.remove(entry)
        this.expired++
      }
      entry = next
    }
  }

  newestKeys(limit: number): number[] {
    const keys: number[] = []
    for (let entry = this.newest; entry !== null && keys.length < limit; entry = entry.older) keys.push(entry.key)
    return keys
  }

  private remove(entry: Entry): void {
    this.entries.delete(entry.key)
    this.unlink(entry)
  }

  private unlink(entry: Entry): void {
    if (entry.newer === null) this.newest = entry.older
    else entry.newer.older = entry.older
    if (entry.older === null) this.oldest = entry.newer
    else entry.older.newer = entry.newer
  }

  private linkNewest(entry: Entry): void {
    entry.newer = null
    entry.older = this.newest
    if (this.newest === null) this.oldest = entry
    else this.newest.newer = entry
    this.newest = entry
  }
}

function drawKey(rng: Rng): number {
  const u = rng.float()
  return Math.floor(u * u * KEYS)
}

function drawProfile(rng: Rng, now: number): Profile {
  const segments = Array.from({ length: rng.below(4) + 2 }, () => rng.below(5000))
  return { segments, bidCents: rng.below(2000), seenAt: now }
}

function putNew(cache: Cache, rng: Rng, key: number, now: number): void {
  const profile = drawProfile(rng, now)
  cache.put(key, profile, now + 50_000 + rng.below(1_000_000))
}

const cache = new Cache(CAPACITY)
let now = 0
const setup = new Rng(1)
for (let n = 0; n < 600_000; n++) {
  now++
  putNew(cache, setup, drawKey(setup), now)
}

run((i) => {
  const rng = new Rng(i + 100)
  const hash = new Hash()
  for (let n = 1; n <= 100_000; n++) {
    now++
    const key = drawKey(rng)
    const action = rng.below(20)
    if (action < 14) {
      const profile = cache.get(key, now)
      if (profile === undefined) {
        putNew(cache, rng, key, now)
      } else {
        hash.add(profile.bidCents)
        hash.add(profile.seenAt)
        for (const segment of profile.segments) hash.add(segment)
      }
    } else if (action < 19) {
      putNew(cache, rng, key, now)
    } else {
      cache.delete(key)
    }
    if (n % 10_000 === 0) cache.sweep(now, 5000)
  }
  for (const n of [cache.size, cache.hits, cache.misses, cache.expired, cache.evicted]) hash.add(n)
  for (const key of cache.newestKeys(1000)) hash.add(key)
  return hash.value
})
