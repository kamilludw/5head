import type { Hash, Rng } from '../../lib/ts/bench.ts'

/** `start` and `end` are days, `YYYY-MM-DD`, both included. */
export type Flight = { id: number; start: string; end: string; budgetCents: number }
export type Line = { id: number; venue: string; flights: Flight[]; blackouts: string[]; tags: Record<string, boolean> }
export type Campaign = { id: string; name: string; status: 'draft' | 'live' | 'paused'; lines: Line[]; revision: number }
export type State = { campaigns: Record<string, Campaign>; order: string[]; nextId: number }

export const TAGS = ['premium', 'roadside', 'indoor', 'night', 'weekend']
export const VENUES = ['airport', 'cinema', 'gym', 'mall', 'metro', 'pub', 'retail', 'street']

export function pick<T>(rng: Rng, from: readonly T[]): T {
  return from[rng.below(from.length)]!
}

export function hashCampaign(hash: Hash, { id, status, lines, revision }: Campaign): void {
  hash.addString(id)
  hash.addString(status)
  hash.add(revision)
  for (const line of lines) {
    hash.add(line.id)
    hash.addString(line.venue)
    for (const { id: flight, start, end, budgetCents } of line.flights) {
      hash.add(flight)
      hash.addString(start)
      hash.addString(end)
      hash.add(budgetCents)
    }
    for (const day of line.blackouts) hash.addString(day)
    for (const tag of TAGS) hash.add(line.tags[tag] ? 1 : 0)
  }
}
