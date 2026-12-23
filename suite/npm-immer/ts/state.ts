import { addDays } from 'date-fns'
import type { Rng } from '../../lib/ts/bench.ts'
import { type Flight, type Line, type State, TAGS, VENUES, pick } from './campaign.ts'
import { formatDay, parseDay } from './days.ts'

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
