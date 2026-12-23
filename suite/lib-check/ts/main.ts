import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos, exp, ln, sin } from '../../lib/ts/math.ts'
import { hashScreen, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < 20_000; n++) {
    const x = (rng.float() - 0.5) * 40
    for (const y of [sin(x), cos(x), exp(x), ln(Math.abs(x) + 1e-9)]) hash.addFloat(y)
  }
  hash.addBytes(Uint8Array.from({ length: rng.below(1000) }, () => rng.below(256)))
  for (const screen of makePool(2000, i)) {
    hashScreen(hash, screen)
    for (const n of hourlyImpressions(screen)) hash.add(n)
  }
  return hash.value
})
