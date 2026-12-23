import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const DATA_SIZE = 1_048_576
const DIGESTS = 2000
const LENGTH_LIMITS = [64, 512, 4096, 16_384]

const BLOCK_SIZE = 64
const DIGEST_SIZE = 32

const INITIAL_STATE = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]

const ROUND_CONSTANTS = Uint32Array.of(
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
)

function rotateRight(x: number, n: number): number {
  return (x >>> n) | (x << (32 - n))
}

function readWord(bytes: Uint8Array, at: number): number {
  return (bytes[at]! << 24) | (bytes[at + 1]! << 16) | (bytes[at + 2]! << 8) | bytes[at + 3]!
}

function writeWord(bytes: Uint8Array, at: number, word: number): void {
  bytes[at] = word >>> 24
  bytes[at + 1] = word >>> 16
  bytes[at + 2] = word >>> 8
  bytes[at + 3] = word
}

class Hasher {
  private readonly state = Uint32Array.from(INITIAL_STATE)
  private readonly schedule = new Uint32Array(64)
  /** The bytes that did not fill a block yet. */
  private readonly rest = new Uint8Array(BLOCK_SIZE)
  private used = 0
  private length = 0

  update(bytes: Uint8Array): void {
    this.length += bytes.length
    let pos = 0
    if (this.used > 0) {
      pos = Math.min(BLOCK_SIZE - this.used, bytes.length)
      this.rest.set(bytes.subarray(0, pos), this.used)
      this.used += pos
      if (this.used < BLOCK_SIZE) return
      this.compress(this.rest, 0)
    }
    for (; pos + BLOCK_SIZE <= bytes.length; pos += BLOCK_SIZE) this.compress(bytes, pos)
    this.rest.set(bytes.subarray(pos))
    this.used = bytes.length - pos
  }

  /** Ends the message; the hasher is of no use afterwards. */
  digest(): Uint8Array {
    const { rest, used, length } = this
    rest[used] = 0x80
    rest.fill(0, used + 1)
    if (used + 1 > BLOCK_SIZE - 8) {
      this.compress(rest, 0)
      rest.fill(0)
    }
    // The length in bits, as 64 bits.
    writeWord(rest, BLOCK_SIZE - 8, Math.floor(length / 2 ** 29))
    writeWord(rest, BLOCK_SIZE - 4, length << 3)
    this.compress(rest, 0)

    const digest = new Uint8Array(DIGEST_SIZE)
    for (const [n, word] of this.state.entries()) writeWord(digest, 4 * n, word)
    return digest
  }

  private compress(bytes: Uint8Array, from: number): void {
    const { state, schedule: w } = this
    for (let t = 0; t < 16; t++) w[t] = readWord(bytes, from + 4 * t)
    for (let t = 16; t < 64; t++) {
      const early = w[t - 15]!
      const late = w[t - 2]!
      const s0 = rotateRight(early, 7) ^ rotateRight(early, 18) ^ (early >>> 3)
      const s1 = rotateRight(late, 17) ^ rotateRight(late, 19) ^ (late >>> 10)
      w[t] = w[t - 16]! + s0 + w[t - 7]! + s1
    }

    let a = state[0]! | 0
    let b = state[1]! | 0
    let c = state[2]! | 0
    let d = state[3]! | 0
    let e = state[4]! | 0
    let f = state[5]! | 0
    let g = state[6]! | 0
    let h = state[7]! | 0
    for (let t = 0; t < 64; t++) {
      const s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
      const choice = (e & f) ^ (~e & g)
      const t1 = (h + s1 + choice + ROUND_CONSTANTS[t]! + w[t]!) | 0
      const s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
      const majority = (a & b) ^ (a & c) ^ (b & c)
      const t2 = (s0 + majority) | 0
      h = g
      g = f
      f = e
      e = (d + t1) | 0
      d = c
      c = b
      b = a
      a = (t1 + t2) | 0
    }
    state[0]! += a
    state[1]! += b
    state[2]! += c
    state[3]! += d
    state[4]! += e
    state[5]! += f
    state[6]! += g
    state[7]! += h
  }
}

function sha256(message: Uint8Array): Uint8Array {
  const hasher = new Hasher()
  hasher.update(message)
  return hasher.digest()
}

function hmacSha256(key: Uint8Array, message: Uint8Array): Uint8Array {
  const keyBlock = new Uint8Array(BLOCK_SIZE)
  keyBlock.set(key.length > BLOCK_SIZE ? sha256(key) : key)
  const inner = new Hasher()
  inner.update(keyBlock.map((byte) => byte ^ 0x36))
  inner.update(message)
  const outer = new Hasher()
  outer.update(keyBlock.map((byte) => byte ^ 0x5c))
  outer.update(inner.digest())
  return outer.digest()
}

function makeData(): Uint8Array {
  const rng = new Rng(1)
  return Uint8Array.from({ length: DATA_SIZE }, () => rng.next() >>> 24)
}

function drawSlice(rng: Rng, data: Uint8Array, length: number): Uint8Array {
  const from = rng.below(data.length - length)
  return data.subarray(from, from + length)
}

const data = makeData()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < DIGESTS; n++) {
    const limit = LENGTH_LIMITS[rng.below(LENGTH_LIMITS.length)]!
    const message = drawSlice(rng, data, rng.below(limit))
    const signed = rng.below(2) === 1
    const digest = signed ? hmacSha256(drawSlice(rng, data, 1 + rng.below(100)), message) : sha256(message)
    hash.addBytes(digest)
  }
  return hash.value
})
