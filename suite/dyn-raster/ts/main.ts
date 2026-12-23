import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makePool } from '../../lib/ts/pool.ts'
import { adler32, crc32 } from './raster.ts'
import { makeScene } from './scene.ts'

const pool = makePool(1000, 1)

run((i) => {
  const rng = new Rng(i)
  const image = makeScene(rng, pool[rng.below(pool.length)]!).shrink(800, 450)
  const lines = image.scanlines()
  const hash = new Hash()
  hash.add(adler32(lines, 1 + image.width * 4))
  hash.add(crc32(lines))
  return hash.value
})
