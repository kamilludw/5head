export type PlayRecord = {
  id: number
  screen: string
  campaign: string
  priceCents: number
  impressions: number
  playedAt: number
}

export type Totals = { plays: number; impressions: number; revenueCents: number }

/** What a worker answers to a block of records. */
export type SortedBlock = { records: PlayRecord[]; totals: Map<string, Totals> }

export function compareRecords(a: PlayRecord, b: PlayRecord): number {
  return b.priceCents - a.priceCents || a.playedAt - b.playedAt || a.id - b.id
}

export function addTotals(totals: Map<string, Totals>, campaign: string, more: Totals): void {
  const sum = totals.get(campaign)
  if (sum === undefined) {
    totals.set(campaign, { ...more })
    return
  }
  sum.plays += more.plays
  sum.impressions += more.impressions
  sum.revenueCents += more.revenueCents
}
