// Writes the export that cli-query reads. Usage, from the repository: bun suite/cli-query/make-input.ts
import { mkdirSync, writeFileSync } from 'node:fs'
import { Rng } from '../lib/ts/bench.ts'
import { type Screen, makePool } from '../lib/ts/pool.ts'

const DAY_MS = 86_400_000
const ADVERTISERS = ['Burger Barn', 'City Theatre', 'Fjord Water', 'Lumen Energy', 'Nordic Air', 'Oak Bank', 'Pixel Phones', 'Swift Parcels', 'Tiger Cola', 'Vela Optics']
const STATUSES = ['draft', 'confirmed', 'confirmed', 'live', 'live', 'cancelled']

const rng = new Rng(1)

function pick(from: string[]): string {
  return from[rng.below(from.length)]!
}

/** `offset` counts from 2026-09-01. */
function day(offset: number): string {
  return new Date(Date.UTC(2026, 8, 1) + offset * DAY_MS).toISOString().slice(0, 10)
}

function makeBooking(screen: Screen) {
  const from = rng.below(120)
  return {
    campaign: `cmp-${String(1 + rng.below(600)).padStart(3, '0')}`,
    advertiser: pick(ADVERTISERS),
    status: pick(STATUSES),
    from: day(from),
    to: day(from + 6 + rng.below(35)),
    share: (1 + rng.below(400)) / 1000,
    cpmCents: Math.floor(screen.floorCents * (0.9 + rng.float())),
  }
}

function exportScreen(screen: Screen) {
  const { code, name, country, city, lat, lon, venue, width, height, floorCents, weeklyImpressions, tags } = screen
  return {
    code,
    name,
    place: { country, city, lat, lon },
    venue,
    size: { width, height },
    floorCents,
    weeklyImpressions,
    closedUntil: rng.below(10) === 0 ? day(rng.below(120)) : null,
    tags,
    bookings: Array.from({ length: rng.below(9) }, () => makeBooking(screen)),
  }
}

const screens = makePool(6000, 1).map(exportScreen)
mkdirSync('out/cli-query', { recursive: true })
writeFileSync('out/cli-query/input.json', JSON.stringify({ network: 'Überblick “Nord”', exportedAt: '2026-10-05T04:00:00Z', screens }))
