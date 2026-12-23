import type { Flight, Line, State } from '../ts/campaign.ts'
import type { Action } from '../ts/draw.ts'
import { isWeekend, lengthInDays } from './calendar.ts'

type LineAction = Exclude<Action, { type: 'copyLine' | 'alignToWeeks' | 'setStatus' | 'moveUp' }>

const { PlainDate } = Temporal

/** Goes `count` days on that are no weekend, or back if it is negative. */
function addBusinessDays(day: Temporal.PlainDate, count: number): Temporal.PlainDate {
  let left = Math.abs(count)
  while (left > 0) {
    day = day.add({ days: Math.sign(count) })
    if (!isWeekend(day)) left--
  }
  return day
}

function addWeeks(day: string, weeks: number): string {
  return PlainDate.from(day).add({ weeks }).toString()
}

function addBudget(flights: Flight[], at: number, cents: number): Flight[] {
  const flight = flights[at]!
  return flights.with(at, { ...flight, budgetCents: flight.budgetCents + cents })
}

/** Flights by start, where those that share a day have become one. */
function mergeOverlaps(flights: Flight[]): Flight[] {
  const byStart = flights.toSorted((a, b) => PlainDate.compare(a.start, b.start) || a.id - b.id)
  const merged: Flight[] = []
  for (const flight of byStart) {
    const last = merged.at(-1)
    if (last === undefined || PlainDate.compare(flight.start, last.end) > 0) {
      merged.push({ ...flight })
      continue
    }
    if (PlainDate.compare(flight.end, last.end) > 0) last.end = flight.end
    last.budgetCents += flight.budgetCents
  }
  return merged
}

/** The fields of a line that an action changes. */
function changeLine({ flights, blackouts, tags }: Line, action: LineAction, newId: () => number): Partial<Line> {
  switch (action.type) {
    case 'shift': {
      const flight = flights[action.flight]!
      const start = addBusinessDays(PlainDate.from(flight.start), action.days)
      const end = start.add({ days: lengthInDays(flight) - 1 })
      return { flights: flights.with(action.flight, { ...flight, start: start.toString(), end: end.toString() }) }
    }
    case 'extend': {
      const flight = flights[action.flight]!
      const month = PlainDate.from(flight.end).add({ months: action.months })
      return { flights: flights.with(action.flight, { ...flight, end: month.with({ day: month.daysInMonth }).toString() }) }
    }
    case 'split': {
      const flight = flights[action.flight]!
      const days = lengthInDays(flight)
      if (days < 2) return {}
      const middle = PlainDate.from(flight.start).add({ days: days >> 1 })
      const rest = Math.floor(flight.budgetCents / 2)
      return {
        flights: flights.toSpliced(
          action.flight,
          1,
          { ...flight, end: middle.subtract({ days: 1 }).toString(), budgetCents: flight.budgetCents - rest },
          { ...flight, id: newId(), start: middle.toString(), budgetCents: rest },
        ),
      }
    }
    case 'cancel':
      return flights.length > 1 ? { flights: flights.toSpliced(action.flight, 1) } : {}
    case 'moveBudget': {
      const cents = Math.floor((flights[action.flight]!.budgetCents * action.percent) / 100)
      return { flights: addBudget(addBudget(flights, action.flight, -cents), (action.flight + 1) % flights.length, cents) }
    }
    case 'blackout': {
      const day = PlainDate.from(flights[action.flight]!.start).add({ days: action.offset }).toString()
      return blackouts.includes(day) ? {} : { blackouts: [...blackouts, day].sort() }
    }
    case 'mergeOverlaps':
      return { flights: mergeOverlaps(flights) }
    case 'toggleTag': {
      const { [action.tag]: isSet, ...others } = tags
      return { tags: isSet ? others : { ...tags, [action.tag]: true } }
    }
  }
}

function copyLine(line: Line, weeks: number, newId: () => number): Line {
  return {
    ...line,
    id: newId(),
    flights: line.flights.map((flight) => ({ ...flight, id: newId(), start: addWeeks(flight.start, weeks), end: addWeeks(flight.end, weeks) })),
  }
}

/** The line with every flight starting on a Monday, on the day it starts now or before. */
function alignToWeeks(line: Line): Line {
  const flights = line.flights.map((flight) => {
    const start = PlainDate.from(flight.start)
    return start.dayOfWeek === 1 ? flight : { ...flight, start: start.subtract({ days: start.dayOfWeek - 1 }).toString() }
  })
  return { ...line, flights }
}

/** The state after an action. Whatever the action leaves alone is shared with the state before. */
export function reduce(state: State, action: Action): State {
  // Only these copies are changed.
  const campaign = { ...state.campaigns[action.campaign]! }
  const next = { ...state, campaigns: { ...state.campaigns, [action.campaign]: campaign } }
  const newId = () => next.nextId++
  campaign.revision++
  switch (action.type) {
    case 'copyLine':
      campaign.lines = [...campaign.lines, copyLine(campaign.lines[action.line]!, action.weeks, newId)]
      return next
    case 'alignToWeeks':
      campaign.lines = campaign.lines.map(alignToWeeks)
      return next
    case 'setStatus':
      campaign.status = action.status
      return next
    case 'moveUp': {
      const at = state.order.indexOf(action.campaign)
      if (at > 0) next.order = state.order.with(at, state.order[at - 1]!).with(at - 1, action.campaign)
      return next
    }
    default: {
      const line = campaign.lines[action.line]!
      campaign.lines = campaign.lines.with(action.line, { ...line, ...changeLine(line, action, newId) })
      return next
    }
  }
}
