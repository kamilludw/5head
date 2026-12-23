import { once } from 'node:events'
import { Worker } from 'node:worker_threads'
import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import { type PlayRecord, type SortedBlock, type Totals, addTotals, compareRecords } from './records.ts'

const RECORDS = 240_000
const THREADS = 4
const BLOCK = 40_000

function makeRecords(rng: Rng): PlayRecord[] {
  return Array.from({ length: RECORDS }, (_, n) => {
    const screen = `SCR-${String(rng.below(20_000)).padStart(6, '0')}`
    const u = rng.float()
    return {
      id: n + 1,
      screen,
      campaign: `cmp-${String(Math.floor(u * u * 500)).padStart(3, '0')}`,
      priceCents: 50 + rng.below(2000),
      impressions: 1 + rng.below(400),
      playedAt: 1_790_000_000 + rng.below(604_800),
    }
  })
}

function merge(blocks: PlayRecord[][]): PlayRecord[] {
  const merged: PlayRecord[] = []
  const positions = blocks.map(() => 0)
  while (true) {
    let first: PlayRecord | undefined
    let from = 0
    for (const [b, block] of blocks.entries()) {
      const head = block[positions[b]!]
      if (head !== undefined && (first === undefined || compareRecords(head, first) < 0)) {
        first = head
        from = b
      }
    }
    if (first === undefined) return merged
    merged.push(first)
    positions[from]!++
  }
}

const records = makeRecords(new Rng(1))
// The build turns worker.ts into worker.js.
const workers = Array.from({ length: THREADS }, () => new Worker(new URL('./worker.js', import.meta.url)))
await Promise.all(workers.map((worker) => once(worker, 'online')))

async function sortBlock(worker: Worker, block: PlayRecord[]): Promise<SortedBlock> {
  const answer = once(worker, 'message')
  worker.postMessage(block)
  const [sorted] = (await answer) as [SortedBlock]
  return sorted
}

async function iterate(i: number): Promise<number> {
  const start = new Rng(i).below(RECORDS - THREADS * BLOCK + 1)
  const blocks = await Promise.all(
    workers.map((worker, t) => sortBlock(worker, records.slice(start + t * BLOCK, start + (t + 1) * BLOCK))),
  )
  const merged = merge(blocks.map((block) => block.records))
  const totals = new Map<string, Totals>()
  for (const block of blocks) {
    for (const [campaign, sum] of block.totals) addTotals(totals, campaign, sum)
  }

  const hash = new Hash()
  for (const record of merged) hash.add(record.id)
  for (const record of merged.slice(0, 1000)) {
    hash.addString(record.screen)
    hash.addString(record.campaign)
  }
  for (const campaign of [...totals.keys()].sort()) {
    const { plays, impressions, revenueCents } = totals.get(campaign)!
    hash.addString(campaign)
    for (const n of [plays, impressions, revenueCents]) hash.add(n)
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
