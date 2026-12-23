import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makePool } from '../../lib/ts/pool.ts'
import { makeScene } from '../ts/scene.ts'

const pool = makePool(1000, 1)

run((i) => {
  const rng = new Rng(i)
  const image = makeScene(rng, pool[rng.below(pool.length)]!).shrink(800, 450)
  const lines = image.scanlines()
  const hash = new Hash()
  hash.add(Bun.hash.adler32(lines))
  hash.add(Bun.hash.crc32(lines))
  return hash.value
})
