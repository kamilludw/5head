import type { Rng } from '../../lib/ts/bench.ts'
import { type Campaign, type State, TAGS, pick } from './campaign.ts'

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
