import { Hash, run } from '../../lib/ts/bench.ts'
import { BLOCKS, BLOCK_BYTES, BUFFER_BYTES, SplitMix64, add64, countKeys, makeIds, u64 } from './int64.ts'

const PRIME_1 = 0x9e3779b185ebca87n
const PRIME_2 = 0xc2b2ae3d27d4eb4fn
const PRIME_3 = 0x165667b19e3779f9n
const PRIME_4 = 0x85ebca77c2b2ae63n
const PRIME_5 = 0x27d4eb2f165667c5n

function rotateLeft(x: bigint, bits: bigint): bigint {
  return u64(x << bits) | (x >> (64n - bits))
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

function hashBlocks(hash: Hash, random: SplitMix64, buffer: Uint8Array): void {
  let digest = 0n
  for (let n = 0; n < BLOCKS; n++) {
    const word = random.next()
    const start = Number((word >> 32n) % BigInt(BUFFER_BYTES - BLOCK_BYTES))
    digest = xxHash64(buffer.subarray(start, start + Number(word % BigInt(BLOCK_BYTES))), digest)
    add64(hash, digest)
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
