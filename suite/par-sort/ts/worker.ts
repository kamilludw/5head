import { parentPort } from 'node:worker_threads'
import { type PlayRecord, type SortedBlock, type Totals, addTotals, compareRecords } from './records.ts'

const port = parentPort!

port.on('message', (records: PlayRecord[]) => {
  records.sort(compareRecords)
  const totals = new Map<string, Totals>()
  for (const { campaign, impressions, priceCents } of records) {
    addTotals(totals, campaign, { plays: 1, impressions, revenueCents: priceCents })
  }
  const answer: SortedBlock = { records, totals }
  port.postMessage(answer)
})
