import { addDays } from 'date-fns'
import type { Rng } from '../../lib/ts/bench.ts'
import { formatDay, parseDay } from './days.ts'

/** `start` and `end` are days, `YYYY-MM-DD`, both included. */
export type Flight = { id: number; start: string; end: string; budgetCents: number }
export type Line = { id: number; venue: string; flights: Flight[]; blackouts: string[]; tags: Record<string, boolean> }
export type Campaign = { id: string; name: string; status: 'draft' | 'live' | 'paused'; lines: Line[]; revision: number }
export type State = { campaigns: Record<string, Campaign>; order: string[]; nextId: number }

export const TAGS = ['premium', 'roadside', 'indoor', 'night', 'weekend']
const VENUES = ['airport', 'cinema', 'gym', 'mall', 'metro', 'pub', 'retail', 'street']

export function pick<T>(rng: Rng, from: readonly T[]): T {
  return from[rng.below(from.length)]!
}

export function makeState(rng: Rng, campaigns: number): State {
  const state: State = { campaigns: {}, order: [], nextId: 1 }
  const firstDay = parseDay('2026-10-05')
  const makeFlight = (): Flight => {
    const start = addDays(firstDay, rng.below(400))
    return { id: state.nextId++, start: formatDay(start), end: formatDay(addDays(start, 3 + rng.below(40))), budgetCents: 10_000 + rng.below(5_000_000) }
  }
  const makeLine = (): Line => ({
    id: state.nextId++,
    venue: pick(rng, VENUES),
    flights: Array.from({ length: 1 + rng.below(4) }, makeFlight),
    blackouts: [],
    tags: { [pick(rng, TAGS)]: true },
  })
  for (let n = 0; n < campaigns; n++) {
    const id = `cmp-${String(n).padStart(3, '0')}`
    state.campaigns[id] = { id, name: `Campaign ${n}`, status: 'draft', lines: Array.from({ length: 1 + rng.below(4) }, makeLine), revision: 0 }
    state.order.push(id)
  }
  return state
}
