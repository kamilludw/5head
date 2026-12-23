import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const NAMES = 100_000
const NAMES_TODAY = 2000
const SUGGESTIONS = 1000
const LOOKUPS = 4000
const LIMIT = 10
const SYLLABLES = [
  'an', 'bel', 'cor', 'dra', 'el', 'fim', 'gor', 'hal', 'in', 'jas', 'kel', 'lor',
  'mi', 'nor', 'ost', 'pra', 'quil', 'ros', 'sta', 'tor', 'um', 'vel', 'wes', 'zan',
]
const LETTERS = 'abcdefghijklmnopqrstuvwxyz'

type Name = { id: number; text: string; weight: number }

function drawName(rng: Rng, id: number): Name {
  let text = ''
  for (let count = 3 + rng.below(2); count > 0; count--) text += SYLLABLES[rng.below(SYLLABLES.length)]!
  if (rng.below(4) !== 0) text += ` ${1 + rng.below(99)}`
  const u = rng.float()
  return { id, text, weight: Math.floor(u * u * u * 1_000_000) }
}

/** The best first. */
function byRank(a: Name, b: Name): number {
  return b.weight - a.weight || a.id - b.id
}

function betterOf(a: Name | undefined, b: Name): Name {
  return a !== undefined && byRank(a, b) < 0 ? a : b
}

class Node {
  readonly children = new Map<string, Node>()
  /** The name that ends here. */
  name: Name | undefined
  /** The best name here or below. */
  best: Name

  constructor(best: Name) {
    this.best = best
  }

  /** Follows the letters of `text` from `start`. */
  walk(text: string, start: number): Node | undefined {
    let node: Node | undefined = this
    for (let at = start; at < text.length && node !== undefined; at++) node = node.children.get(text[at]!)
    return node
  }
}

/** A name, or a node that stands for all names below it. */
type Candidate = { best: Name; node: Node | undefined }

/** A binary heap with the best candidate on top. */
class CandidateHeap {
  private readonly items: Candidate[] = []

  push(item: Candidate): void {
    const { items } = this
    let i = items.length
    items.push(item)
    while (i > 0) {
      const parent = (i - 1) >> 1
      if (byRank(item.best, items[parent]!.best) > 0) break
      items[i] = items[parent]!
      i = parent
    }
    items[i] = item
  }

  pop(): Candidate | undefined {
    const { items } = this
    const top = items[0]
    const last = items.pop()
    if (last !== undefined && items.length > 0) this.siftDown(last)
    return top
  }

  /** Puts `item` in the place of the top and lets it sink. */
  private siftDown(item: Candidate): void {
    const { items } = this
    let i = 0
    for (;;) {
      let child = 2 * i + 1
      if (child >= items.length) break
      if (child + 1 < items.length && byRank(items[child + 1]!.best, items[child]!.best) < 0) child++
      if (byRank(item.best, items[child]!.best) < 0) break
      items[i] = items[child]!
      i = child
    }
    items[i] = item
  }
}

class Trie {
  private readonly root: Node

  /** Of at least one name. */
  constructor(names: Name[]) {
    this.root = new Node(names[0]!)
    for (const name of names) this.insert(name)
  }

  insert(name: Name): void {
    let node = this.root
    node.best = betterOf(node.best, name)
    for (const letter of name.text) {
      let child = node.children.get(letter)
      if (child === undefined) {
        child = new Node(name)
        node.children.set(letter, child)
      } else {
        child.best = betterOf(child.best, name)
      }
      node = child
    }
    node.name = betterOf(node.name, name)
  }

  /** The best names that start with `prefix`. */
  suggest(prefix: string): Name[] {
    const names: Name[] = []
    const start = this.root.walk(prefix, 0)
    if (start === undefined) return names
    const heap = new CandidateHeap()
    heap.push({ best: start.best, node: start })
    for (let top = heap.pop(); top !== undefined; top = heap.pop()) {
      const { best, node } = top
      if (node === undefined) {
        names.push(best)
        if (names.length === LIMIT) break
        continue
      }
      if (node.name !== undefined) heap.push({ best: node.name, node: undefined })
      for (const child of node.children.values()) heap.push({ best: child.best, node: child })
    }
    return names
  }

  /** The names within one edit of `query`, in no particular order. */
  lookup(query: string): Name[] {
    const names: Name[] = []
    const add = (name: Name | undefined) => {
      if (name !== undefined && !names.includes(name)) names.push(name)
    }
    let node: Node | undefined = this.root
    for (let at = 0; at < query.length && node !== undefined; at++) {
      add(node.walk(query, at + 1)?.name)
      for (const [letter, child] of node.children) {
        add(child.walk(query, at)?.name)
        if (letter !== query[at]) add(child.walk(query, at + 1)?.name)
      }
      node = node.children.get(query[at]!)
    }
    if (node !== undefined) {
      add(node.name)
      for (const child of node.children.values()) add(child.name)
    }
    return names
  }
}

function misspell(rng: Rng, text: string): string {
  const at = rng.below(text.length)
  const kind = rng.below(3)
  const letter = kind === 0 ? '' : LETTERS[rng.below(LETTERS.length)]!
  return text.slice(0, at) + letter + text.slice(kind === 2 ? at : at + 1)
}

function hashNames(hash: Hash, names: Name[]): void {
  hash.add(names.length)
  for (const { id } of names) hash.add(id)
}

const setupRng = new Rng(1)
const names = Array.from({ length: NAMES }, (_, id) => drawName(setupRng, id))
const index = new Trie(names)

run((i) => {
  const rng = new Rng(i + 2)
  const hash = new Hash()
  const today = Array.from({ length: NAMES_TODAY }, (_, n) => drawName(rng, NAMES + n))
  const todayIndex = new Trie(today)
  const drawText = () => (rng.below(8) === 0 ? today[rng.below(NAMES_TODAY)]! : names[rng.below(NAMES)]!).text

  for (let n = 0; n < SUGGESTIONS; n++) {
    const text = drawText()
    const prefix = text.slice(0, 1 + rng.below(6))
    const suggestions = [...index.suggest(prefix), ...todayIndex.suggest(prefix)].sort(byRank)
    hashNames(hash, suggestions.slice(0, LIMIT))
  }
  for (let n = 0; n < LOOKUPS; n++) {
    let query = misspell(rng, drawText())
    if (rng.below(4) === 0) query = misspell(rng, query)
    hashNames(hash, [...index.lookup(query), ...todayIndex.lookup(query)].sort(byRank))
  }
  return hash.value
})
