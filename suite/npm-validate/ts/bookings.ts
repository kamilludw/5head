import type { Hash, Rng } from '../../lib/ts/bench.ts'

export type Settings = {
  pacing?: { mode?: string; dailyCapCents?: number }
  report?: { weekly?: boolean; recipients?: string[] }
}
type Line = { venue: string; width: number; height: number; hours: number[] }
export type Booking = {
  id: string
  advertiser: { name: string; email: string }
  startDay: number
  endDay: number
  budgetCents: number
  prices: Record<string, number>
  lines: Line[]
  settings: Settings
  notes?: string
}
export type Statement = {
  advertiser: string
  bookings: number
  budgetCents: number
  countries: string[]
  venues: Record<string, number>
  settings: Settings
}

const ADVERTISERS = ['Burger Barn', 'City Theatre', 'Fjord Water', 'Lumen Energy', 'Nordic Air', 'Oak Bank', 'Pixel Phones', 'Swift Parcels', 'Tiger Cola', 'Vela Optics']
export const VENUES = ['airport', 'cinema', 'gym', 'mall', 'metro', 'pub', 'retail', 'street']
export const COUNTRIES = ['BE', 'DK', 'FI', 'GB', 'NL', 'NO', 'PL', 'SE']
export const DEFAULTS: Settings = { pacing: { mode: 'even', dailyCapCents: 0 }, report: { weekly: false, recipients: ['ops@example.com'] } }

export function pick<T>(rng: Rng, from: T[]): T {
  return from[rng.below(from.length)]!
}

function makeSettings(rng: Rng): Settings {
  const settings: Settings = {}
  if (rng.below(2) === 0) settings.pacing = { dailyCapCents: rng.below(100_000) }
  if (rng.below(4) === 0) settings.pacing = { ...settings.pacing, mode: pick(rng, ['fast', 'late']) }
  if (rng.below(3) === 0) settings.report = { weekly: true, recipients: [`team${rng.below(9)}@example.com`] }
  return settings
}

export function makeBooking(rng: Rng, n: number): Booking {
  const name = pick(rng, ADVERTISERS)
  const startDay = rng.below(700)
  const countries = Array.from({ length: 1 + rng.below(3) }, () => pick(rng, COUNTRIES))
  const booking: Booking = {
    id: `BK-${String(n).padStart(6, '0')}`,
    advertiser: { name, email: `${name.toLowerCase().replace(' ', '.')}@example.com` },
    startDay,
    endDay: startDay + rng.below(30),
    budgetCents: 1 + rng.below(5_000_000),
    prices: Object.fromEntries(countries.map((country) => [country, 100 + rng.below(2000)])),
    lines: Array.from({ length: 1 + rng.below(4) }, () => ({
      venue: pick(rng, VENUES),
      width: pick(rng, [1080, 1920, 768]),
      height: pick(rng, [1920, 1080, 1366]),
      hours: Array.from({ length: 1 + rng.below(6) }, () => rng.below(24)),
    })),
    settings: makeSettings(rng),
  }
  if (rng.below(3) === 0) booking.notes = `Call ${pick(rng, ADVERTISERS)} first`
  return booking
}

export function hashStatement(hash: Hash, statement: Statement): void {
  hash.addString(statement.advertiser)
  hash.add(statement.bookings)
  hash.add(statement.budgetCents)
  for (const country of statement.countries) hash.addString(country)
  for (const venue of VENUES) hash.add(statement.venues[venue] ?? 0)
  const { pacing, report } = statement.settings
  hash.addString(pacing?.mode ?? '')
  hash.add(pacing?.dailyCapCents ?? 0)
  hash.add(report?.weekly ? 1 : 0)
  for (const recipient of report?.recipients ?? []) hash.addString(recipient)
}
