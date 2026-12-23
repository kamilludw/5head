import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { BLOCKS, BLOCK_SPREAD, MIN_BLOCK, SOURCE_SIZE, sources as originals } from '../ts/sources.ts'

/** zlib's Z_HUFFMAN_ONLY: no search for matches, so all of the output is codes for single bytes. */
const HUFFMAN_ONLY = 2

// `deflateSync` does not take a view that may be of shared memory, which the type of the sources leaves open.
const sources = originals.map((source) => new Uint8Array(source))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < BLOCKS; n++) {
    const source = sources[rng.below(sources.length)]!
    const size = MIN_BLOCK + rng.below(BLOCK_SPREAD)
    const from = rng.below(SOURCE_SIZE - size)
    const block = source.subarray(from, from + size)
    const packed = Bun.deflateSync(block, { strategy: HUFFMAN_ONLY })
    if (Buffer.compare(Bun.inflateSync(packed), block) !== 0) throw new Error(`block ${n} did not survive`)
    if (i % 8 === 7) hash.addBytes(packed)
    else hash.add(packed.length)
  }
  return hash.value
})
