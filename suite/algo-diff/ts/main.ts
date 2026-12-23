import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const DOCUMENTS = 8
const LINES = 3000
const CONTEXT = 3
const WORDS = [
  'screen', 'loop', 'slot', 'region', 'street', 'floor', 'price', 'window', 'hour', 'day', 'list', 'map',
  'when', 'then', 'else', 'return', 'set', 'get', 'from', 'to', 'count', 'limit', 'first', 'last',
]

/** The old lines from oldStart up to oldEnd give way to the new lines from newStart up to newEnd. */
type Change = { oldStart: number; oldEnd: number; newStart: number; newEnd: number }

const PREFIXES = { keep: ' ', drop: '-', add: '+' }
type HunkLine = { kind: keyof typeof PREFIXES; text: string }
type Hunk = { oldStart: number; oldCount: number; newStart: number; newCount: number; lines: HunkLine[] }

function drawLine(rng: Rng): string {
  const indent = '  '.repeat(rng.below(4))
  const kind = rng.below(10)
  if (kind === 0) return ''
  if (kind === 1) return `${indent}}`
  const words = Array.from({ length: 2 + rng.below(6) }, () => WORDS[rng.below(WORDS.length)]!)
  return indent + words.join(' ')
}

function makeDocument(seed: number): string {
  const rng = new Rng(seed)
  return Array.from({ length: LINES }, () => drawLine(rng)).join('\n')
}

function revise(rng: Rng, text: string): string {
  const lines = text.split('\n')
  const revised: string[] = []
  for (let at = 0; at < lines.length; at++) {
    const fate = rng.below(100)
    if (fate < 3) continue
    if (fate === 9) {
      at += rng.below(20)
      continue
    }
    const fresh = fate < 9 ? 1 : fate === 10 ? 1 + rng.below(20) : 0
    for (let n = 0; n < fresh; n++) revised.push(drawLine(rng))
    if (fate >= 6) revised.push(lines[at]!)
  }
  return revised.join('\n')
}

/** Equal lines get equal numbers. */
function numberLines(lines: string[], numbers: Map<string, number>): Int32Array {
  return Int32Array.from(lines, (line) => {
    let number = numbers.get(line)
    if (number === undefined) {
      number = numbers.size
      numbers.set(line, number)
    }
    return number
  })
}

/** Whether the best way to diagonal k in round d adds a line, coming from k + 1; `centre` is where diagonal 0 is. */
function comesByAdding(reach: Int32Array, centre: number, k: number, d: number): boolean {
  return k === -d || (k !== d && reach[centre + k - 1]! < reach[centre + k + 1]!)
}

/** Myers' greedy algorithm: for each round but the last, how far each diagonal from -d to d got in the old version. */
function findRounds(old: Int32Array, fresh: Int32Array): Int32Array[] {
  const rounds: Int32Array[] = []
  const centre = old.length + fresh.length + 1
  const reach = new Int32Array(2 * centre + 1)
  for (let d = 0; ; d++) {
    for (let k = -d; k <= d; k += 2) {
      let x = comesByAdding(reach, centre, k, d) ? reach[centre + k + 1]! : reach[centre + k - 1]! + 1
      let y = x - k
      while (x < old.length && y < fresh.length && old[x] === fresh[y]) {
        x++
        y++
      }
      reach[centre + k] = x
      if (x >= old.length && y >= fresh.length) return rounds
    }
    rounds.push(reach.slice(centre - d, centre + d + 1))
  }
}

/** Follows the rounds back from the end of both versions. */
function findChanges(rounds: Int32Array[], oldLength: number, newLength: number): Change[] {
  const changes: Change[] = []
  let x = oldLength
  let y = newLength
  for (let d = rounds.length; d > 0; d--) {
    const reach = rounds[d - 1]!
    const k = x - y
    const isAdded = comesByAdding(reach, d - 1, k, d)
    const from = isAdded ? k + 1 : k - 1
    const oldStart = reach[d - 1 + from]!
    const newStart = oldStart - from
    const oldEnd = isAdded ? oldStart : oldStart + 1
    const newEnd = isAdded ? newStart + 1 : newStart
    const next = changes.at(-1)
    if (next !== undefined && next.oldStart === oldEnd && next.newStart === newEnd) {
      next.oldStart = oldStart
      next.newStart = newStart
    } else {
      changes.push({ oldStart, oldEnd, newStart, newEnd })
    }
    x = oldStart
    y = newStart
  }
  return changes.reverse()
}

function makeHunk(changes: Change[], old: string[], fresh: string[]): Hunk {
  const first = changes[0]!
  const before = Math.min(first.oldStart, CONTEXT)
  const oldStart = first.oldStart - before
  const lines: HunkLine[] = []
  const add = (kind: HunkLine['kind'], from: string[], start: number, end: number) => {
    for (let at = start; at < end; at++) lines.push({ kind, text: from[at]! })
  }
  let at = oldStart
  let added = 0
  let dropped = 0
  for (const change of changes) {
    add('keep', old, at, change.oldStart)
    add('drop', old, change.oldStart, change.oldEnd)
    add('add', fresh, change.newStart, change.newEnd)
    dropped += change.oldEnd - change.oldStart
    added += change.newEnd - change.newStart
    at = change.oldEnd
  }
  add('keep', old, at, Math.min(at + CONTEXT, old.length))
  return {
    oldStart,
    oldCount: lines.length - added,
    newStart: first.newStart - before,
    newCount: lines.length - dropped,
    lines,
  }
}

function makeHunks(changes: Change[], old: string[], fresh: string[]): Hunk[] {
  const hunks: Hunk[] = []
  let start = 0
  for (let n = 1; n <= changes.length; n++) {
    if (n < changes.length && changes[n]!.oldStart - changes[n - 1]!.oldEnd <= 2 * CONTEXT) continue
    hunks.push(makeHunk(changes.slice(start, n), old, fresh))
    start = n
  }
  return hunks
}

function formatPatch(hunks: Hunk[]): string {
  let text = ''
  for (const { oldStart, oldCount, newStart, newCount, lines } of hunks) {
    text += `@@ -${oldStart + 1},${oldCount} +${newStart + 1},${newCount} @@\n`
    for (const line of lines) text += `${PREFIXES[line.kind]}${line.text}\n`
  }
  return text
}

function applyPatch(old: string[], hunks: Hunk[]): string[] {
  const result: string[] = []
  let at = 0
  for (const hunk of hunks) {
    while (at < hunk.oldStart) result.push(old[at++]!)
    for (const { kind, text } of hunk.lines) {
      if (kind !== 'add' && old[at++] !== text) throw new Error(`the patch does not fit at line ${at}`)
      if (kind !== 'drop') result.push(text)
    }
  }
  while (at < old.length) result.push(old[at++]!)
  return result
}

const documents = Array.from({ length: DOCUMENTS }, (_, n) => makeDocument(n + 1))
const encoder = new TextEncoder()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (const text of documents) {
    const revised = revise(rng, text)
    const old = text.split('\n')
    const fresh = revised.split('\n')

    const numbers = new Map<string, number>()
    const rounds = findRounds(numberLines(old, numbers), numberLines(fresh, numbers))
    const hunks = makeHunks(findChanges(rounds, old.length, fresh.length), old, fresh)
    const patch = encoder.encode(formatPatch(hunks))
    if (applyPatch(old, hunks).join('\n') !== revised) throw new Error('the patch does not lead to the new version')

    hash.add(rounds.length)
    for (const { oldStart, oldCount, newStart, newCount } of hunks) {
      hash.add(oldStart)
      hash.add(oldCount)
      hash.add(newStart)
      hash.add(newCount)
    }
    hash.add(patch.length)
    if (i % 8 === 7) hash.addBytes(patch)
  }
  return hash.value
})
