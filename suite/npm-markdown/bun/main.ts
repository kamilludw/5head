import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { list, makeArticle, pick } from '../ts/articles.ts'
import { renderPage } from './page.ts'

const encoder = new TextEncoder()
const setup = new Rng(1)
const articles = list(200, () => makeArticle(setup))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < 12; n++) {
    const bytes = encoder.encode(renderPage(pick(rng, articles)))
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  return hash.value
})
