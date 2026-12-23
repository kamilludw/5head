import type { Hash } from '../../lib/ts/bench.ts'

export const BUFFER_BYTES = 524_288
export const BLOCKS = 8000
export const BLOCK_BYTES = 256
const KEYS = 160_000
const BUCKETS = 64
const IDS = 500_000
const NODES = 4

const FNV_OFFSET = 0xcbf29ce484222325n
const FNV_PRIME = 0x100000001b3n

const CLOCK_START = 1_700_000_000_000n
const CLOCK_STEPS = [-2n, 1n, 2n, 3n]
const TIME_SHIFT = 22n
const NODE_SHIFT = 12n
const NODE_MASK = 1023n
const SEQUENCE_MASK = 4095n

export function u64(x: bigint): bigint {
  return BigInt.asUintN(64, x)
}

export class SplitMix64 {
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

export function add64(hash: Hash, x: bigint): void {
  hash.add(Number(x >> 32n))
  hash.add(Number(x & 0xffffffffn))
}

export function countKeys(hash: Hash, random: SplitMix64, buffer: Uint8Array): void {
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

export function makeIds(hash: Hash, random: SplitMix64): void {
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
