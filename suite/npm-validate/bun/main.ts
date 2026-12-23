import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Booking, DEFAULTS, type Settings, type Statement, hashStatement, makeBooking, pick } from '../ts/bookings.ts'
import { type Issue, isBooking } from './validate.ts'

/** The booking with one mistake in it. */
function spoil(rng: Rng, booking: Booking): unknown {
  switch (rng.below(8)) {
    case 0: {
      const missing = pick(rng, ['id', 'advertiser', 'budgetCents', 'lines'])
      return Object.fromEntries(Object.entries(booking).filter(([name]) => name !== missing))
    }
    case 1:
      return { ...booking, budgetCents: String(booking.budgetCents) }
    case 2:
      return { ...booking, endDay: 800 + rng.below(100) }
    case 3:
      return { ...booking, prices: { ...booking.prices, XX: 5 } }
    case 4:
      return { ...booking, id: booking.id.toLowerCase(), advertiser: { ...booking.advertiser, email: 'nobody' } }
    case 5:
      return { ...booking, lines: [] }
    case 6:
      return { ...booking, lines: booking.lines.map((line) => ({ ...line, venue: 'moon', hours: [...line.hours, 24] })) }
    default:
      return { ...booking, colour: 'red' }
  }
}

/** The settings of all bookings over the defaults. Later bookings win, field by field. */
function mergeSettings(bookings: Booking[]): Settings {
  const pacing = { ...DEFAULTS.pacing }
  const report = { ...DEFAULTS.report }
  for (const { settings } of bookings) {
    Object.assign(pacing, settings.pacing)
    Object.assign(report, settings.report)
  }
  return { pacing, report }
}

function countVenues(bookings: Booking[]): Record<string, number> {
  const counts: Record<string, number> = {}
  for (const { venue } of bookings.flatMap(({ lines }) => lines)) counts[venue] = (counts[venue] ?? 0) + 1
  return counts
}

function makeStatements(bookings: Booking[]): Statement[] {
  const statements = [...Map.groupBy(bookings, ({ advertiser }) => advertiser.name)].map(([advertiser, group]) => ({
    advertiser,
    bookings: group.length,
    budgetCents: group.reduce((sum, { budgetCents }) => sum + budgetCents, 0),
    countries: [...new Set(group.flatMap(({ prices }) => Object.keys(prices)))].sort(),
    venues: countVenues(group),
    settings: mergeSettings(group),
  }))
  return statements.sort((a, b) => b.budgetCents - a.budgetCents || (a.advertiser < b.advertiser ? -1 : 1))
}

const BOOKINGS = 20_000
const BATCH = 6000
const CHECKED_TWICE = 700

const setup = new Rng(1)
const bookings = Array.from({ length: BOOKINGS }, (_, n) => {
  const booking = makeBooking(setup, n)
  const isGood = setup.below(6) !== 0
  return { isGood, content: isGood ? booking : spoil(setup, booking) }
})

run((i) => {
  const hash = new Hash()
  const from = new Rng(i).below(BOOKINGS - BATCH)
  const valid: Booking[] = []
  for (const [n, { isGood, content }] of bookings.slice(from, from + BATCH).entries()) {
    const issues: Issue[] = []
    const isValid = isBooking(content, issues)
    // The original shows these to a second validator. Here the same one looks again, so that as many checks are made.
    if (n < CHECKED_TWICE) isBooking(content, issues)
    if (isValid !== isGood) throw new Error(`booking ${from + n} should be ${isGood ? 'valid' : 'invalid'}`)
    if (isValid) {
      valid.push(content)
      continue
    }
    hash.add(n)
    for (const { path, rule } of issues) {
      hash.addString(path)
      hash.addString(rule)
    }
  }
  for (const statement of makeStatements(valid)) hashStatement(hash, statement)
  return hash.value
})
