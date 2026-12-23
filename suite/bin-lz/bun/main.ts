import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { BLOCK_SIZE, LOG_SIZE, TEXT_SIZE, makeLog } from '../ts/log.ts'

/** The fastest, and the nearest to LZ4: one hash table and the first match it offers. */
const LEVEL = 1

const log = makeLog()

run((i) => {
  const start = new Rng(i).below(LOG_SIZE - TEXT_SIZE + 1)
  const hash = new Hash()
  for (let from = start; from < start + TEXT_SIZE; from += BLOCK_SIZE) {
    const block = log.subarray(from, from + BLOCK_SIZE)
    const packed = Bun.zstdCompressSync(block, { level: LEVEL })
    if (!Bun.zstdDecompressSync(packed).equals(block)) throw new Error(`the block at ${from} did not survive`)
    if (i % 8 === 7) hash.addBytes(packed)
    else hash.add(packed.length)
  }
  return hash.value
})
