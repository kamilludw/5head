import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makeModule } from '../ts/modules.ts'

const MODULES = 120
const BATCH = 10

/** Bun's types do not have `minify` yet. */
const options: Bun.TranspilerOptions & { minify: { identifiers: boolean } } = {
  loader: 'js',
  // Shorten names and print, but leave the code as it is.
  minify: { identifiers: true },
  deadCodeElimination: false,
}
const transpiler = new Bun.Transpiler(options)
const encoder = new TextEncoder()
const setup = new Rng(1)
const modules = Array.from({ length: MODULES }, () => makeModule(setup))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < BATCH; n++) {
    const bytes = encoder.encode(transpiler.transformSync(modules[rng.below(MODULES)]!))
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  return hash.value
})
