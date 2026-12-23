import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { DIGESTS, LENGTH_LIMITS, drawSlice, makeData } from '../ts/data.ts'

function sha256(message: Uint8Array): Uint8Array {
  return Bun.CryptoHasher.hash('sha256', message)
}

function hmacSha256(key: Uint8Array, message: Uint8Array): Uint8Array {
  return new Bun.CryptoHasher('sha256', key).update(message).digest()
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
