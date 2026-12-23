import { nextMessage } from '../../lib/bun/worker.ts'
import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import { BLOCKS } from '../ts/log.ts'
import type { Report } from '../ts/stages.ts'
import type { Stage } from './worker.ts'

const ENRICHERS = 2
const QUEUE = 4
const ROUND_BLOCKS = 240

function startWorker(stage: Stage, ports: MessagePort[]): Worker {
  // The build turns worker.ts into worker.js.
  const worker = new Worker(new URL('./worker.js', import.meta.url))
  worker.postMessage(stage, ports)
  return worker
}

const parsed = Array.from({ length: ENRICHERS }, () => new MessageChannel())
const enriched = Array.from({ length: ENRICHERS }, () => new MessageChannel())
const outputs = parsed.map((channel) => channel.port1)
const inputs = enriched.map((channel) => channel.port2)
const parser = startWorker({ name: 'parse', outputs, credits: QUEUE, blocks: ROUND_BLOCKS }, outputs)
const enrichers = parsed.map(({ port2: input }, n) => {
  const output = enriched[n]!.port1
  return startWorker({ name: 'enrich', input, output, credits: QUEUE / ENRICHERS }, [input, output])
})
const aggregator = startWorker({ name: 'aggregate', inputs }, inputs)
const workers = [parser, ...enrichers, aggregator]
await Promise.all(workers.map(nextMessage))

async function iterate(i: number): Promise<number> {
  const answer = nextMessage<Report>(aggregator)
  parser.postMessage(new Rng(i).below(BLOCKS - ROUND_BLOCKS + 1))
  const { rejects, places, campaigns } = await answer

  const hash = new Hash()
  for (const n of [rejects.unreadable, rejects.forged, rejects.unknown]) hash.add(n)
  for (const key of [...places.keys()].sort()) {
    const { plays, qualified, impressions, revenueCents } = places.get(key)!
    hash.addString(key)
    for (const n of [plays, qualified, impressions, revenueCents]) hash.add(n)
  }
  for (const name of [...campaigns.keys()].sort()) {
    const { advertiser, plays, revenueCents, screens, last } = campaigns.get(name)!
    hash.addString(name)
    hash.addString(advertiser)
    for (const n of [plays, revenueCents, screens, last.id]) hash.add(n)
    hash.addString(last.screen)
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
for (const worker of workers) worker.terminate()
printResult(checksum.value, iterationsMs)
