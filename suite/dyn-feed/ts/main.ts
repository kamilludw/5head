import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, makePool } from '../../lib/ts/pool.ts'
import { type RawFixtures, type RawPrices, type RawStock, type RawWeather, type Snapshot, loadFeeds } from './feeds.ts'
import { CAMPAIGNS, decide } from './rules.ts'

const START = 1_798_020_000
const CODES = ['clear', 'fair', 'partly', 'overcast', 'drizzle', 'showers', 'sleet', 'snow', 'mist', 'haze']
const TEAMS = ['Malmö FF', 'Brighton & Hove', "Queen's Park", 'Atlético', 'Brøndby', 'Köln', 'Ajax', 'Cork City']
const STATUSES = ['live', 'live', 'scheduled', 'scheduled', 'scheduled', 'final', 'postponed', 'suspended']
const SKUS = ['umbrella', 'lemonade', 'scarf', 'flat-white', 'poncho', 'sun-cream', 'gloves', 'iced-tea', 'boots', 'cap', 'muffin', 'thermos']

function takenAt(s: number): number {
  return START + s * 10_800
}

function makeSnapshot(s: number, cities: string[]): Snapshot {
  const rng = new Rng(100 + s)
  const now = takenAt(s)
  const weather: RawWeather = {
    observations: [...cities, ...cities].map((city) => ({
      city,
      at: now - rng.below(3600),
      code: CODES[rng.below(10)]!,
      tempDeci: makeTemperature(rng),
    })),
  }
  const fixtures: RawFixtures = {
    matches: Array.from({ length: 200 }, (_, id) => ({
      id,
      country: COUNTRIES[rng.below(12)]!,
      home: TEAMS[rng.below(8)]!,
      away: TEAMS[rng.below(8)]!,
      kickoff: now - 7200 + rng.below(43_200),
      status: STATUSES[rng.below(8)]!,
      score: rng.below(4) === 0 ? null : { home: rng.below(5), away: rng.below(5) },
      updatedAt: now - rng.below(900),
    })),
  }
  const stock: RawStock = {
    stores: [...cities, ...cities.filter((_, c) => c % 10 === 0)].map((city) => ({
      city,
      updatedAt: now - rng.below(4500),
      levels: SKUS.map((sku) => ({
        sku,
        qty: rng.below(40) - 2,
        reserved: rng.below(3) === 0 ? rng.below(8) : null,
      })),
    })),
  }
  const prices: RawPrices = {
    prices: COUNTRIES.flatMap((country) =>
      SKUS.map((sku) => ({
        country,
        sku,
        cents: rng.below(3000) - 50,
        listCents: rng.below(2) === 0 ? 1500 + rng.below(2500) : null,
        validUntil: now - 600 + rng.below(20_000),
      })),
    ),
  }
  const texts = [weather, fixtures, stock, prices].map((feed) => JSON.stringify(feed))
  if (s < 4) texts[s] = texts[s]!.slice(0, -2)
  return { weather: texts[0]!, fixtures: texts[1]!, stock: texts[2]!, prices: texts[3]! }
}

function makeTemperature(rng: Rng): number | null {
  const kind = rng.below(20)
  return kind === 0 ? null : kind === 1 ? 9999 : rng.below(480) - 120
}

function citiesOf(pool: Screen[]): string[] {
  return [...new Set(pool.map((s) => s.city))]
}

const encoder = new TextEncoder()

const pool = makePool(25_000, 1)
const cities = citiesOf(pool)
const snapshots = Array.from({ length: 7 }, (_, s) => makeSnapshot(s, cities))

run((i) => {
  const now = takenAt(i % 7) + new Rng(i).below(1800)
  const feeds = loadFeeds(snapshots[i % 7]!)
  const states = Object.entries(feeds).map(([name, { status, kept, rejected }]) => ({ name, status, kept, rejected }))
  const decisions = pool.map((screen) => decide(screen, CAMPAIGNS[(screen.id + i) % 4]!, feeds, now))

  const hash = new Hash()
  const bytes = encoder.encode(JSON.stringify({ now, feeds: states, decisions }))
  if (i % 8 === 7) hash.addBytes(bytes)
  else hash.add(bytes.length)
  return hash.value
})
