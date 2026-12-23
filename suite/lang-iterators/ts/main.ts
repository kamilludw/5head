import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const QUERIES = 400
const AUDIENCE = 4000
const SCREENS = 250
const FAR = 1_000_000

function* range(from: number, to: number): Generator<number> {
  for (let n = from; n < to; n++) yield n
}

function* map<T, U>(source: Iterable<T>, transform: (item: T) => U): Generator<U> {
  for (const item of source) yield transform(item)
}

function* filter<T>(source: Iterable<T>, test: (item: T) => boolean): Generator<T> {
  for (const item of source) if (test(item)) yield item
}

function* flatMap<T, U>(source: Iterable<T>, expand: (item: T) => Iterable<U>): Generator<U> {
  for (const item of source) yield* expand(item)
}

function* takeWhile<T>(source: Iterable<T>, test: (item: T) => boolean): Generator<T> {
  for (const item of source) {
    if (!test(item)) return
    yield item
  }
}

function* zip<A, B>(left: Iterable<A>, right: Iterable<B>): Generator<[A, B]> {
  const others = right[Symbol.iterator]()
  try {
    for (const item of left) {
      const other = others.next()
      if (other.done) return
      yield [item, other.value]
    }
  } finally {
    others.return?.()
  }
}

function* chunk<T>(source: Iterable<T>, size: number): Generator<T[]> {
  let items: T[] = []
  for (const item of source) {
    items.push(item)
    if (items.length === size) {
      yield items
      items = []
    }
  }
  if (items.length > 0) yield items
}

function reduce<T, R>(source: Iterable<T>, step: (result: R, item: T) => R, initial: R): R {
  let result = initial
  for (const item of source) result = step(result, item)
  return result
}

/** A scrambled uint32. */
function mix(seed: number, n: number): number {
  const h = Math.imul(n ^ seed, 0x9e3779b1)
  return (h ^ (h >>> 15)) >>> 0
}

function roll(total: number, n: number): number {
  return (Math.imul(total, 31) + n) >>> 0
}

function audienceBlocks(seed: number, first: number, size: number): number {
  const scrambled = map(range(first, first + AUDIENCE), (n) => mix(seed, n))
  const present = filter(scrambled, (h) => h % 10 < 7)
  const audience = map(present, (h) => h % 1000)
  const sums = map(chunk(audience, size), (block) => block.reduce((a, b) => a + b, 0))
  return reduce(sums, roll, 0)
}

function openHours(seed: number): number {
  const hours = flatMap(range(0, SCREENS), (screen) =>
    map(range(5 + (screen % 4), 20 + (screen % 5)), (hour) => mix(seed, screen * 24 + hour) % 500),
  )
  const busy = filter(hours, (audience) => audience >= 50)
  return reduce(busy, (a, b) => a + b, 0)
}

function bidsInWindow(seed: number, first: number, end: number): number {
  const times = map(range(0, FAR), (n) => n * 50 + (mix(seed, n) % 50))
  const bids = map(range(first, first + FAR), (n) => 100 + (mix(seed, n) % 900))
  const offers = zip(
    takeWhile(times, (time) => time < end),
    bids,
  )
  const kept = filter(offers, ([time, bid]) => (time + bid) % 3 !== 0)
  return reduce(kept, (total, [time, bid]) => roll(total, time ^ bid), 0)
}

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let q = 0; q < QUERIES; q++) {
    const seed = rng.next()
    const first = rng.below(1_000_000)
    const size = 8 + rng.below(17)
    const end = 50_000 + rng.below(100_000)
    hash.add(audienceBlocks(seed, first, size))
    hash.add(openHours(seed))
    hash.add(bidsInWindow(seed, first, end))
  }
  return hash.value
})
