import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import { BoundedQueue, Semaphore } from './sync.ts'

const SCREENS = 10_000
const PERMITS = 64
const QUEUE_CAPACITY = 128
const COLLECTORS = 16
const PARTS = 4

type Report = { screen: number; state: number }
type Outcome = { screen: number; value: number }

function mix(a: number, b: number): number {
  const x = Math.imul(a ^ b, 0x9e3779b1)
  return (x ^ (x >>> 15)) >>> 0
}

async function step(state: number, word: number): Promise<number> {
  await Promise.resolve()
  return mix(state, word)
}

async function probe(base: number, screen: number, permits: Semaphore, queue: BoundedQueue<Report>): Promise<void> {
  await permits.acquire()
  let state = mix(base, screen)
  const steps = 3 + (state % 4)
  for (let n = 0; n < steps; n++) state = await step(state, n)
  permits.release()
  await queue.send({ screen, state })
}

async function computePart(state: number, part: number): Promise<number> {
  const first = await step(mix(state, part), 0)
  return step(first, 1)
}

async function collect(queue: BoundedQueue<Report>): Promise<Outcome[]> {
  const outcomes: Outcome[] = []
  while (true) {
    const report = await queue.receive()
    if (report === undefined) return outcomes
    const { screen, state } = report
    const parts = await Promise.all(Array.from({ length: PARTS }, (_, part) => computePart(state, part)))
    outcomes.push({ screen, value: parts.reduce(mix, state) })
  }
}

async function iterate(i: number): Promise<number> {
  const base = new Rng(i).next()
  const permits = new Semaphore(PERMITS)
  const queue = new BoundedQueue<Report>(QUEUE_CAPACITY)
  const collectors = Array.from({ length: COLLECTORS }, () => collect(queue))
  await Promise.all(Array.from({ length: SCREENS }, (_, screen) => probe(base, screen, permits, queue)))
  queue.close()

  const values = new Uint32Array(SCREENS)
  for (const outcomes of await Promise.all(collectors)) {
    for (const { screen, value } of outcomes) values[screen] = value
  }
  const hash = new Hash()
  for (const value of values) hash.add(value)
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
printResult(checksum.value, iterationsMs)
