import { Database } from 'bun:sqlite'
import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { LIVE, TEXTS, makeText, makeWords } from '../ts/texts.ts'

type Result = { doc: number; score: number }

const words = makeWords(new Rng(1))
const textRng = new Rng(2)
const texts = Array.from({ length: TEXTS }, () => makeText(textRng, words, 20 + textRng.below(80)))

const db = new Database(':memory:')
// Contentless: the texts are at hand, so the table is only the index. `ascii` makes tokens of letters and digits.
db.run(`CREATE VIRTUAL TABLE docs USING fts5(text, content='', contentless_delete=1, tokenize='ascii')`)
const insert = db.query<void, [number, string]>('INSERT INTO docs (rowid, text) VALUES (?, ?)')
const remove = db.query<void, [number]>('DELETE FROM docs WHERE rowid = ?')
const search = db.query<Result, [string]>('SELECT rowid AS doc, bm25(docs) AS score FROM docs WHERE docs MATCH ? ORDER BY score, doc LIMIT 10')

/** Matches documents with any of the words. */
function toMatch(text: string): string {
  const terms = new Set(text.toLowerCase().match(/[a-z0-9]+/g))
  return Array.from(terms, (term) => `"${term}"`).join(' OR ')
}

const live = Array.from({ length: LIVE }, (_, doc) => doc)
let nextDoc = LIVE

const replaceSome = db.transaction((rng: Rng) => {
  for (let n = 0; n < 100; n++) {
    const slot = rng.below(LIVE)
    remove.run(live[slot]!)
    insert.run(nextDoc, texts[nextDoc % TEXTS]!)
    live[slot] = nextDoc
    nextDoc++
  }
})

db.transaction(() => {
  for (const doc of live) insert.run(doc, texts[doc]!)
})()

run((i) => {
  const rng = new Rng(i + 10)
  const hash = new Hash()
  replaceSome(rng)
  for (let n = 0; n < 60; n++) {
    const results = search.all(toMatch(makeText(rng, words, 3)))
    hash.add(results.length)
    for (const { doc, score } of results) {
      hash.add(doc)
      hash.addFloat(score)
    }
  }
  return hash.value
})
