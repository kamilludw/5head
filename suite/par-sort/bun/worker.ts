import { type PlayRecord, type SortedBlock, type Totals, addTotals, compareRecords } from '../ts/records.ts'

declare const self: Worker

self.onmessage = ({ data: records }: MessageEvent<PlayRecord[]>) => {
  records.sort(compareRecords)
  const totals = new Map<string, Totals>()
  for (const { campaign, impressions, priceCents } of records) {
    addTotals(totals, campaign, { plays: 1, impressions, revenueCents: priceCents })
  }
  const answer: SortedBlock = { records, totals }
  self.postMessage(answer)
}
self.postMessage('ready')
