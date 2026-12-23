import { addBusinessDays, addDays, addMonths, addWeeks, areIntervalsOverlapping, compareAsc, differenceInCalendarDays, lastDayOfMonth, max, startOfISOWeek, subDays } from 'date-fns'
import { type Draft, current } from 'immer'
import type { Rng } from '../../lib/ts/bench.ts'
import { formatDay, parseDay } from './days.ts'
import { type Campaign, type Flight, type State, TAGS, pick } from './state.ts'

/** `line` and `flight` are positions. */
type FlightRef = { campaign: string; line: number; flight: number }
type LineRef = Omit<FlightRef, 'flight'>
export type Action =
  | ({ type: 'shift'; days: number } & FlightRef)
  | ({ type: 'extend'; months: number } & FlightRef)
  | ({ type: 'split' } & FlightRef)
  | ({ type: 'cancel' } & FlightRef)
  | ({ type: 'moveBudget'; percent: number } & FlightRef)
  | ({ type: 'blackout'; offset: number } & FlightRef)
  | ({ type: 'mergeOverlaps' } & LineRef)
  | ({ type: 'copyLine'; weeks: number } & LineRef)
  | ({ type: 'toggleTag'; tag: string } & LineRef)
  | { type: 'alignToWeeks'; campaign: string }
  | { type: 'setStatus'; campaign: string; status: Campaign['status'] }
  | { type: 'moveUp'; campaign: string }

export function drawAction(rng: Rng, state: State): Action {
  const campaign = pick(rng, state.order)
  const { lines } = state.campaigns[campaign]!
  const line = rng.below(lines.length)
  const flight = rng.below(lines[line]!.flights.length)
  const at = { campaign, line, flight }
  switch (rng.below(12)) {
    case 0:
      return { type: 'shift', days: rng.below(20) - 8, ...at }
    case 1:
      return { type: 'extend', months: 1 + rng.below(2), ...at }
    case 2:
      return { type: 'split', ...at }
    case 3:
      return { type: 'cancel', ...at }
    case 4:
      return { type: 'moveBudget', percent: 5 + rng.below(60), ...at }
    case 5:
      return { type: 'blackout', offset: rng.below(30), ...at }
    case 6:
      return { type: 'mergeOverlaps', campaign, line }
    case 7:
      return { type: 'copyLine', weeks: 1 + rng.below(8), campaign, line }
    case 8:
      return { type: 'toggleTag', tag: pick(rng, TAGS), campaign, line }
    case 9:
      return { type: 'alignToWeeks', campaign }
    case 10:
      return { type: 'setStatus', status: pick(rng, ['draft', 'live', 'paused'] as const), campaign }
    default:
      return { type: 'moveUp', campaign }
  }
}

function lengthInDays({ start, end }: Flight): number {
  return differenceInCalendarDays(parseDay(end), parseDay(start)) + 1
}

/** Changes the draft; whatever it leaves alone is shared with the state before. */
export function reduce(state: Draft<State>, action: Action): void {
  const campaign = state.campaigns[action.campaign]!
  campaign.revision++
  switch (action.type) {
    case 'shift': {
      const flight = campaign.lines[action.line]!.flights[action.flight]!
      const days = lengthInDays(flight)
      const start = addBusinessDays(parseDay(flight.start), action.days)
      flight.start = formatDay(start)
      flight.end = formatDay(addDays(start, days - 1))
      return
    }
    case 'extend': {
      const flight = campaign.lines[action.line]!.flights[action.flight]!
      flight.end = formatDay(lastDayOfMonth(addMonths(parseDay(flight.end), action.months)))
      return
    }
    case 'split': {
      const { flights } = campaign.lines[action.line]!
      const flight = flights[action.flight]!
      const days = lengthInDays(flight)
      if (days < 2) return
      const middle = addDays(parseDay(flight.start), days >> 1)
      const rest = Math.floor(flight.budgetCents / 2)
      flights.splice(action.flight + 1, 0, { id: state.nextId++, start: formatDay(middle), end: flight.end, budgetCents: rest })
      flight.end = formatDay(subDays(middle, 1))
      flight.budgetCents -= rest
      return
    }
    case 'cancel': {
      const { flights } = campaign.lines[action.line]!
      if (flights.length > 1) flights.splice(action.flight, 1)
      return
    }
    case 'moveBudget': {
      const { flights } = campaign.lines[action.line]!
      const flight = flights[action.flight]!
      const next = flights[(action.flight + 1) % flights.length]!
      const cents = Math.floor((flight.budgetCents * action.percent) / 100)
      flight.budgetCents -= cents
      next.budgetCents += cents
      return
    }
    case 'blackout': {
      const line = campaign.lines[action.line]!
      const day = formatDay(addDays(parseDay(line.flights[action.flight]!.start), action.offset))
      if (line.blackouts.includes(day)) return
      line.blackouts.push(day)
      line.blackouts.sort()
      return
    }
    case 'mergeOverlaps': {
      const line = campaign.lines[action.line]!
      line.flights = mergeOverlaps(current(line.flights))
      return
    }
    case 'copyLine': {
      const copy = structuredClone(current(campaign.lines[action.line]!))
      copy.id = state.nextId++
      for (const flight of copy.flights) {
        flight.id = state.nextId++
        flight.start = formatDay(addWeeks(parseDay(flight.start), action.weeks))
        flight.end = formatDay(addWeeks(parseDay(flight.end), action.weeks))
      }
      campaign.lines.push(copy)
      return
    }
    case 'toggleTag': {
      const { tags } = campaign.lines[action.line]!
      if (tags[action.tag]) delete tags[action.tag]
      else tags[action.tag] = true
      return
    }
    case 'alignToWeeks':
      for (const { flights } of campaign.lines) {
        for (const flight of flights) flight.start = formatDay(startOfISOWeek(parseDay(flight.start)))
      }
      return
    case 'setStatus':
      campaign.status = action.status
      return
    case 'moveUp': {
      const at = state.order.indexOf(action.campaign)
      if (at === 0) return
      state.order[at] = state.order[at - 1]!
      state.order[at - 1] = action.campaign
      return
    }
  }
}

/** Flights by start, where those that share a day have become one. */
function mergeOverlaps(flights: readonly Flight[]): Flight[] {
  const byStart = flights.toSorted((a, b) => compareAsc(parseDay(a.start), parseDay(b.start)) || a.id - b.id)
  const interval = ({ start, end }: Flight) => ({ start: parseDay(start), end: parseDay(end) })
  const merged: Flight[] = []
  for (const flight of byStart) {
    const last = merged.at(-1)
    if (last !== undefined && areIntervalsOverlapping(interval(last), interval(flight), { inclusive: true })) {
      last.end = formatDay(max([parseDay(last.end), parseDay(flight.end)]))
      last.budgetCents += flight.budgetCents
    } else {
      merged.push({ ...flight })
    }
  }
  return merged
}
