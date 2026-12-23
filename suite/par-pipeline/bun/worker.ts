import { nextMessage } from '../../lib/bun/worker.ts'
import { makeLog } from '../ts/log.ts'
import { Receiver, Sender } from './queue.ts'
import { type Batch, type EnrichedPlay, type Play, Tables, addBatch, makeReport, makeTotals, parseBlock } from '../ts/stages.ts'

/** What travels through the queues; null ends a round. */
type Item<T> = Batch<T> | null
export type Stage =
  | { name: 'parse'; outputs: MessagePort[]; credits: number; blocks: number }
  | { name: 'enrich'; input: MessagePort; output: MessagePort; credits: number }
  | { name: 'aggregate'; inputs: MessagePort[] }

declare const self: Worker

function parse({ outputs, credits, blocks }: Extract<Stage, { name: 'parse' }>): void {
  const log = makeLog()
  const enrichers = outputs.map((port) => new Sender<Item<Play>>(port, credits))
  self.onmessage = async ({ data: firstBlock }: MessageEvent<number>) => {
    for (let n = 0; n < blocks; n++) {
      await enrichers[n % enrichers.length]!.send(parseBlock(log[firstBlock + n]!, firstBlock + n))
    }
    for (const enricher of enrichers) await enricher.send(null)
  }
}

async function enrich({ input, output, credits }: Extract<Stage, { name: 'enrich' }>): Promise<void> {
  const tables = new Tables()
  const parsed = new Receiver<Item<Play>>([input])
  const aggregator = new Sender<Item<EnrichedPlay>>(output, credits)
  while (true) {
    const batch = await parsed.receive()
    await aggregator.send(batch === null ? null : tables.enrich(batch))
  }
}

async function aggregate({ inputs }: Extract<Stage, { name: 'aggregate' }>): Promise<void> {
  const enriched = new Receiver<Item<EnrichedPlay>>(inputs)
  while (true) {
    const totals = makeTotals()
    let open = inputs.length
    while (open > 0) {
      const batch = await enriched.receive()
      if (batch === null) open--
      else addBatch(totals, batch)
    }
    self.postMessage(makeReport(totals))
  }
}

const stage = await nextMessage<Stage>(self)
if (stage.name === 'parse') parse(stage)
else if (stage.name === 'enrich') void enrich(stage)
else void aggregate(stage)
self.postMessage('ready')
