import { Hash, run } from '../../lib/ts/bench.ts'

const BUFFER_BYTES = 524_288
const BLOCKS = 8000
const BLOCK_BYTES = 256
const KEYS = 160_000
const BUCKETS = 64
const IDS = 500_000
const NODES = 4

const PRIME_1 = 0x9e3779b185ebca87n
const PRIME_2 = 0xc2b2ae3d27d4eb4fn
const PRIME_3 = 0x165667b19e3779f9n
const PRIME_4 = 0x85ebca77c2b2ae63n
const PRIME_5 = 0x27d4eb2f165667c5n
const FNV_OFFSET = 0xcbf29ce484222325n
const FNV_PRIME = 0x100000001b3n

const CLOCK_START = 1_700_000_000_000n
const CLOCK_STEPS = [-2n, 1n, 2n, 3n]
const TIME_SHIFT = 22n
const NODE_SHIFT = 12n
const NODE_MASK = 1023n
const SEQUENCE_MASK = 4095n

function u64(x: bigint): bigint {
  return BigInt.asUintN(64, x)
}

function rotateLeft(x: bigint, bits: bigint): bigint {
  return u64(x << bits) | (x >> (64n - bits))
}

class SplitMix64 {
  private state: bigint

  constructor(seed: bigint) {
    this.state = seed
  }

  next(): bigint {
    this.state = u64(this.state + 0x9e3779b97f4a7c15n)
    let z = this.state
    z = u64((z ^ (z >> 30n)) * 0xbf58476d1ce4e5b9n)
    z = u64((z ^ (z >> 27n)) * 0x94d049bb133111ebn)
    return z ^ (z >> 31n)
  }
}

function mixLane(lane: bigint, word: bigint): bigint {
  return u64(rotateLeft(u64(lane + word * PRIME_2), 31n) * PRIME_1)
}

function mergeLane(hash: bigint, lane: bigint): bigint {
  return u64((hash ^ mixLane(0n, lane)) * PRIME_1 + PRIME_4)
}

function xxHash64(bytes: Uint8Array, seed: bigint): bigint {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const length = bytes.length
  let at = 0
  let hash: bigint
  if (length >= 32) {
    let a = u64(seed + PRIME_1 + PRIME_2)
    let b = u64(seed + PRIME_2)
    let c = seed
    let d = u64(seed - PRIME_1)
    for (; at + 32 <= length; at += 32) {
      a = mixLane(a, view.getBigUint64(at, true))
      b = mixLane(b, view.getBigUint64(at + 8, true))
      c = mixLane(c, view.getBigUint64(at + 16, true))
      d = mixLane(d, view.getBigUint64(at + 24, true))
    }
    hash = u64(rotateLeft(a, 1n) + rotateLeft(b, 7n) + rotateLeft(c, 12n) + rotateLeft(d, 18n))
    for (const lane of [a, b, c, d]) hash = mergeLane(hash, lane)
  } else {
    hash = u64(seed + PRIME_5)
  }
  hash = u64(hash + BigInt(length))

  for (; at + 8 <= length; at += 8) {
    hash ^= mixLane(0n, view.getBigUint64(at, true))
    hash = u64(rotateLeft(hash, 27n) * PRIME_1 + PRIME_4)
  }
  if (at + 4 <= length) {
    hash ^= u64(BigInt(view.getUint32(at, true)) * PRIME_1)
    hash = u64(rotateLeft(hash, 23n) * PRIME_2 + PRIME_3)
    at += 4
  }
  for (; at < length; at++) {
    hash ^= u64(BigInt(view.getUint8(at)) * PRIME_5)
    hash = u64(rotateLeft(hash, 11n) * PRIME_1)
  }

  hash = u64((hash ^ (hash >> 33n)) * PRIME_2)
  hash = u64((hash ^ (hash >> 29n)) * PRIME_3)
  return hash ^ (hash >> 32n)
}

function fnv1a(bytes: Uint8Array): bigint {
  let hash = FNV_OFFSET
  for (const byte of bytes) hash = u64((hash ^ BigInt(byte)) * FNV_PRIME)
  return hash
}

/** Ids that grow with time, and never repeat for a node even if the clock goes back. */
class IdMaker {
  private readonly node: bigint
  private time = 0n
  private sequence = 0n

  constructor(node: bigint) {
    this.node = node
  }

  next(clock: bigint): bigint {
    if (clock > this.time) {
      this.time = clock
      this.sequence = 0n
    } else if (this.sequence < SEQUENCE_MASK) {
      this.sequence++
    } else {
      this.time++
      this.sequence = 0n
    }
    return (this.time << TIME_SHIFT) | (this.node << NODE_SHIFT) | this.sequence
  }
}

function add64(hash: Hash, x: bigint): void {
  hash.add(Number(x >> 32n))
  hash.add(Number(x & 0xffffffffn))
}

function hashBlocks(hash: Hash, random: SplitMix64, buffer: Uint8Array): void {
  let digest = 0n
  for (let n = 0; n < BLOCKS; n++) {
    const word = random.next()
    const start = Number((word >> 32n) % BigInt(BUFFER_BYTES - BLOCK_BYTES))
    digest = xxHash64(buffer.subarray(start, start + Number(word % BigInt(BLOCK_BYTES))), digest)
    add64(hash, digest)
  }
}

function countKeys(hash: Hash, random: SplitMix64, buffer: Uint8Array): void {
  const buckets = new Array<number>(BUCKETS).fill(0)
  let sum = 0n
  for (let n = 0; n < KEYS; n++) {
    const word = random.next()
    const start = Number((word >> 32n) % BigInt(BUFFER_BYTES - BLOCK_BYTES))
    const key = fnv1a(buffer.subarray(start, start + 8 + Number(word % 24n)))
    buckets[Number(key >> 58n)]!++
    sum = u64(sum + key)
  }
  for (const count of buckets) hash.add(count)
  add64(hash, sum)
}

function makeIds(hash: Hash, random: SplitMix64): void {
  const makers = Array.from({ length: NODES }, (_, node) => new IdMaker(BigInt(node)))
  const ids: bigint[] = []
  let clock = CLOCK_START
  for (let n = 0; n < IDS; n++) {
    const word = random.next()
    if (word >> 51n === 0n) clock += CLOCK_STEPS[Number((word >> 2n) & 3n)]!
    ids.push(makers[Number(word & 3n)]!.next(clock))
  }
  ids.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0))

  const nodes = Array.from({ length: NODES }, () => ({ milliseconds: 0, highest: 0n }))
  let fold = 0n
  for (const id of ids) {
    fold = u64((fold ^ id) * FNV_PRIME)
    const node = nodes[Number((id >> NODE_SHIFT) & NODE_MASK)]!
    const sequence = id & SEQUENCE_MASK
    if (sequence === 0n) node.milliseconds++
    if (sequence > node.highest) node.highest = sequence
  }
  add64(hash, fold)
  for (const { milliseconds, highest } of nodes) {
    hash.add(milliseconds)
    hash.add(Number(highest))
  }
}

run((i) => {
  const random = new SplitMix64(BigInt(i))
  const buffer = new Uint8Array(BUFFER_BYTES)
  const view = new DataView(buffer.buffer)
  for (let at = 0; at < BUFFER_BYTES; at += 8) view.setBigUint64(at, random.next(), true)

  const hash = new Hash()
  hashBlocks(hash, random, buffer)
  countKeys(hash, random, buffer)
  makeIds(hash, random)
  return hash.value
})
