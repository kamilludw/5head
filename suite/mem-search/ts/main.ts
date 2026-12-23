import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { ln } from '../../lib/ts/math.ts'

const WORDS = 20_000
const TEXTS = 30_000
const LIVE = 20_000
const K1 = 1.2
const B = 0.75
const SYLLABLES = ['ba', 'cor', 'den', 'el', 'fi', 'gra', 'hu', 'in', 'jo', 'kel', 'li', 'mon', 'ne', 'or', 'pa', 'qui', 'ra', 'sto', 'ti', 'ul', 'ver', 'wa', 'xe', 'zo']
const SEPARATORS = [' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ', ', '. ', '-']

type Posting = { doc: number; count: number }
type Result = { doc: number; score: number }

function isWordChar(code: number): boolean {
  return (code >= 97 && code <= 122) || (code >= 48 && code <= 57)
}

function tokenise(text: string): string[] {
  const lower = text.toLowerCase()
  const tokens: string[] = []
  let start = 0
  for (let i = 0; i <= lower.length; i++) {
    if (i < lower.length && isWordChar(lower.charCodeAt(i))) continue
    if (i > start) tokens.push(lower.slice(start, i))
    start = i + 1
  }
  return tokens
}

function isBetter(a: Result, b: Result): boolean {
  return a.score !== b.score ? a.score > b.score : a.doc < b.doc
}

/** Keeps the best `limit` results in a heap with the worst of them on top. */
class TopResults {
  private readonly limit: number
  private readonly heap: Result[] = []

  constructor(limit: number) {
    this.limit = limit
  }

  offer(result: Result): void {
    const { heap } = this
    if (heap.length < this.limit) {
      heap.push(result)
      this.siftUp(heap.length - 1)
    } else if (isBetter(result, heap[0]!)) {
      heap[0] = result
      this.siftDown(0)
    }
  }

  bestFirst(): Result[] {
    return this.heap.toSorted((a, b) => (isBetter(a, b) ? -1 : 1))
  }

  private siftUp(from: number): void {
    const { heap } = this
    let i = from
    while (i > 0) {
      const parent = (i - 1) >> 1
      if (!isBetter(heap[parent]!, heap[i]!)) return
      this.swap(i, parent)
      i = parent
    }
  }

  private siftDown(from: number): void {
    const { heap } = this
    let i = from
    while (true) {
      let worst = i
      for (const child of [2 * i + 1, 2 * i + 2]) {
        if (child < heap.length && isBetter(heap[worst]!, heap[child]!)) worst = child
      }
      if (worst === i) return
      this.swap(i, worst)
      i = worst
    }
  }

  private swap(i: number, j: number): void {
    const moved = this.heap[i]!
    this.heap[i] = this.heap[j]!
    this.heap[j] = moved
  }
}

class Index {
  totalLength = 0
  private readonly postings = new Map<string, Posting[]>()
  private readonly lengths = new Map<number, number>()

  get termCount(): number {
    return this.postings.size
  }

  /** `doc` must be higher than any before it. */
  add(doc: number, text: string): void {
    const tokens = tokenise(text)
    const counts = new Map<string, number>()
    for (const token of tokens) counts.set(token, (counts.get(token) ?? 0) + 1)
    for (const [term, count] of counts) {
      const list = this.postings.get(term)
      if (list === undefined) this.postings.set(term, [{ doc, count }])
      else list.push({ doc, count })
    }
    this.lengths.set(doc, tokens.length)
    this.totalLength += tokens.length
  }

  /** `text` must be what the document was added with. */
  remove(doc: number, text: string): void {
    const tokens = tokenise(text)
    for (const term of new Set(tokens)) {
      const list = this.postings.get(term)!
      list.splice(findPosting(list, doc), 1)
      if (list.length === 0) this.postings.delete(term)
    }
    this.lengths.delete(doc)
    this.totalLength -= tokens.length
  }

  search(query: string, limit: number): Result[] {
    const average = this.totalLength / this.lengths.size
    const scores = new Map<number, number>()
    for (const term of new Set(tokenise(query))) {
      const list = this.postings.get(term)
      if (list === undefined) continue
      const idf = ln(1 + (this.lengths.size - list.length + 0.5) / (list.length + 0.5))
      for (const { doc, count } of list) {
        const norm = K1 * (1 - B + (B * this.lengths.get(doc)!) / average)
        const score = (idf * (count * (K1 + 1))) / (count + norm)
        scores.set(doc, (scores.get(doc) ?? 0) + score)
      }
    }
    const top = new TopResults(limit)
    for (const [doc, score] of scores) top.offer({ doc, score })
    return top.bestFirst()
  }
}

/** The position of `doc`, which must be there. */
function findPosting(list: Posting[], doc: number): number {
  let low = 0
  let high = list.length
  while (low < high) {
    const mid = (low + high) >> 1
    if (list[mid]!.doc < doc) low = mid + 1
    else high = mid
  }
  return low
}

function makeWords(rng: Rng): string[] {
  return Array.from({ length: WORDS }, () => {
    let word = ''
    for (let n = 2 + rng.below(3); n > 0; n--) word += SYLLABLES[rng.below(24)]!
    return word
  })
}

function makeText(rng: Rng, words: string[], count: number): string {
  let text = ''
  for (let n = 0; n < count; n++) {
    const u = rng.float()
    const word = words[Math.floor(u * u * u * WORDS)]!
    text += rng.below(8) === 0 ? word[0]!.toUpperCase() + word.slice(1) : word
    if (n < count - 1) text += SEPARATORS[rng.below(16)]!
  }
  return text
}

const words = makeWords(new Rng(1))
const textRng = new Rng(2)
const texts = Array.from({ length: TEXTS }, () => makeText(textRng, words, 20 + textRng.below(80)))
const index = new Index()
const live = Array.from({ length: LIVE }, (_, doc) => doc)
for (const doc of live) index.add(doc, texts[doc]!)
let nextDoc = LIVE

run((i) => {
  const rng = new Rng(i + 10)
  const hash = new Hash()
  for (let n = 0; n < 100; n++) {
    const slot = rng.below(LIVE)
    const old = live[slot]!
    index.remove(old, texts[old % TEXTS]!)
    index.add(nextDoc, texts[nextDoc % TEXTS]!)
    live[slot] = nextDoc
    nextDoc++
  }
  for (let n = 0; n < 60; n++) {
    const results = index.search(makeText(rng, words, 3), 10)
    hash.add(results.length)
    for (const { doc, score } of results) {
      hash.add(doc)
      hash.addFloat(score)
    }
  }
  hash.add(index.termCount)
  hash.add(index.totalLength)
  return hash.value
})
