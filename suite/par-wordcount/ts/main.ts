import { once } from 'node:events'
import { Worker } from 'node:worker_threads'
import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import type { Part } from './worker.ts'

const TEXT_BYTES = 20_000_000
const THREADS = 4
const PART_BYTES = 4_000_000
const VOCABULARY = 100_000
const TOP = 1000

const SYLLABLES = [
  'ba', 'con', 'de', 'el', 'fi', 'gra', 'ho', 'in', 'ju', 'ker', 'lo', 'men',
  'na', 'or', 'pla', 'que', 'ri', 'sta', 'tion', 'un', 'ver', 'wi', 'yo', 'zen',
]

function makeText(rng: Rng): string {
  const vocabulary = Array.from({ length: VOCABULARY }, () =>
    Array.from({ length: 1 + rng.below(4) }, () => SYLLABLES[rng.below(SYLLABLES.length)]!).join(''),
  )
  const pieces: string[] = []
  let length = 0
  let startsSentence = true
  while (length < TEXT_BYTES) {
    const u = rng.float()
    let piece = vocabulary[Math.floor(u * u * u * VOCABULARY)]!
    if (startsSentence || rng.below(20) === 0) piece = piece[0]!.toUpperCase() + piece.slice(1)
    const next = rng.below(16)
    startsSentence = next === 1
    if (next === 0) piece += ', '
    else if (next === 1) piece += '. '
    else if (next === 2) piece += '-'
    else if (next === 3) piece += '\n'
    else if (next === 4) piece += ` ${rng.below(1000)} `
    else piece += ' '
    pieces.push(piece)
    length += piece.length
  }
  return pieces.join('')
}

const text = Buffer.from(makeText(new Rng(1)), 'latin1')
const shared = new SharedArrayBuffer(text.length)
const bytes = new Uint8Array(shared)
bytes.set(text)
// The build turns worker.ts into worker.js.
const url = new URL('./worker.js', import.meta.url)
const workers = Array.from({ length: THREADS }, () => new Worker(url, { workerData: shared }))
await Promise.all(workers.map((worker) => once(worker, 'online')))

function isLetter(byte: number): boolean {
  const lower = byte | 0x20
  return lower >= 0x61 && lower <= 0x7a
}

/** The first place from `at` on that is not inside a word. */
function findCut(at: number): number {
  while (at < bytes.length && isLetter(bytes[at]!)) at++
  return at
}

async function countPart(worker: Worker, part: Part): Promise<Map<string, number>> {
  const answer = once(worker, 'message')
  worker.postMessage(part)
  const [counts] = (await answer) as [Map<string, number>]
  return counts
}

async function iterate(i: number): Promise<number> {
  const start = new Rng(i).below(TEXT_BYTES - THREADS * PART_BYTES + 1)
  const cuts = Array.from({ length: THREADS + 1 }, (_, t) => findCut(start + t * PART_BYTES))
  const parts = await Promise.all(workers.map((worker, t) => countPart(worker, { from: cuts[t]!, to: cuts[t + 1]! })))

  const totals = new Map<string, number>()
  let words = 0
  for (const counts of parts) {
    for (const [word, count] of counts) {
      totals.set(word, (totals.get(word) ?? 0) + count)
      words += count
    }
  }
  const ranked = [...totals].sort(([a, m], [b, n]) => n - m || (a < b ? -1 : 1))

  const hash = new Hash()
  hash.add(words)
  hash.add(totals.size)
  for (const [word, count] of ranked.slice(0, TOP)) {
    hash.addString(word)
    hash.add(count)
  }
  return hash.value
}

const rounds = Number(process.argv[2] ?? 10)
const iterationsMs: number[] = []
const checksum = new Hash()
for (let i = 0; i < rounds; i++) {
  const start = performance.now()
  const result = await iterate(i)
  iterationsMs.push(performance.now() - start)
  checksum.add(result)
}
await Promise.all(workers.map((worker) => worker.terminate()))
printResult(checksum.value, iterationsMs)
