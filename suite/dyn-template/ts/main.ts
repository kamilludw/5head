import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, makePool } from '../../lib/ts/pool.ts'
import { parse, render } from './engine.ts'
import { makeFeed, screenScope } from './feed.ts'
import { TEMPLATES } from './templates.ts'

const encoder = new TextEncoder()

const pool = makePool(5000, 1)

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  const templates = TEMPLATES.map(parse)
  const feeds = new Map(COUNTRIES.map((country) => [country, makeFeed(rng)]))
  for (let n = 0; n < 4000; n++) {
    const screen = pool[rng.below(pool.length)]!
    const html = render(templates[n % templates.length]!, [feeds.get(screen.country)!, screenScope(screen)])
    const bytes = encoder.encode(html)
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  return hash.value
})
