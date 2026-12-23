import { Hash, run } from '../../lib/ts/bench.ts'
import { BLOCKS, BLOCK_BYTES, BUFFER_BYTES, SplitMix64, add64, countKeys, makeIds } from '../ts/int64.ts'

function hashBlocks(hash: Hash, random: SplitMix64, buffer: Uint8Array): void {
  let digest = 0n
  for (let n = 0; n < BLOCKS; n++) {
    const word = random.next()
    const start = Number((word >> 32n) % BigInt(BUFFER_BYTES - BLOCK_BYTES))
    digest = Bun.hash.xxHash64(buffer.subarray(start, start + Number(word % BigInt(BLOCK_BYTES))), digest)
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
