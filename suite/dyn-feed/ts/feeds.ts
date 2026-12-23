export type Sky = 'sun' | 'cloud' | 'rain' | 'snow' | 'fog'
export type Weather = { at: number; sky: Sky; tempDeci: number }
/** Live if it has a score. */
export type Match = { id: number; at: number; home: string; away: string; kickoff: number; score?: Score }
export type Stock = { at: number; available: Map<string, number> }
export type Price = { cents: number; wasCents?: number; discountPct: number; validUntil: number }

export type Feed<T> = { status: 'ok' | 'unavailable'; kept: number; rejected: number; byKey: Map<string, T> }
export type Feeds = {
  weather: Feed<Weather>
  fixtures: Feed<Match[]>
  stock: Feed<Stock>
  prices: Feed<Map<string, Price>>
}

type Score = { home: number; away: number }

/** What the providers send. */
export type RawWeather = { observations: { city: string; at: number; code: string; tempDeci: number | null }[] }
export type RawFixtures = {
  matches: {
    id: number
    country: string
    home: string
    away: string
    kickoff: number
    status: string
    score: Score | null
    updatedAt: number
  }[]
}
export type RawStock = {
  stores: { city: string; updatedAt: number; levels: { sku: string; qty: number; reserved: number | null }[] }[]
}
export type RawPrices = {
  prices: { country: string; sku: string; cents: number; listCents: number | null; validUntil: number }[]
}

export type Snapshot = { weather: string; fixtures: string; stock: string; prices: string }

export function loadFeeds(snapshot: Snapshot): Feeds {
  return {
    weather: load(snapshot.weather, decodeWeather, normaliseWeather),
    fixtures: load(snapshot.fixtures, decodeFixtures, normaliseFixtures),
    stock: load(snapshot.stock, decodeStock, normaliseStock),
    prices: load(snapshot.prices, decodePrices, normalisePrices),
  }
}

function load<R, T>(text: string, decode: (json: unknown) => R, normalise: (raw: R) => Feed<T>): Feed<T> {
  let raw: R
  try {
    raw = decode(JSON.parse(text))
  } catch {
    return { status: 'unavailable', kept: 0, rejected: 0, byKey: new Map() }
  }
  return normalise(raw)
}

const SKY_OF_CODE = new Map<string, Sky>([
  ['clear', 'sun'],
  ['fair', 'sun'],
  ['partly', 'cloud'],
  ['overcast', 'cloud'],
  ['drizzle', 'rain'],
  ['showers', 'rain'],
  ['sleet', 'snow'],
  ['snow', 'snow'],
  ['mist', 'fog'],
])

function normaliseWeather(raw: RawWeather): Feed<Weather> {
  const byKey = new Map<string, Weather>()
  let rejected = 0
  for (const { city, at, code, tempDeci } of raw.observations) {
    const sky = SKY_OF_CODE.get(code)
    if (sky === undefined || tempDeci === null || Math.abs(tempDeci) > 600) {
      rejected++
      continue
    }
    const known = byKey.get(city)
    if (known === undefined || known.at < at) byKey.set(city, { at, sky, tempDeci })
  }
  return { status: 'ok', kept: raw.observations.length - rejected, rejected, byKey }
}

function normaliseFixtures(raw: RawFixtures): Feed<Match[]> {
  const byKey = new Map<string, Match[]>()
  let kept = 0
  let rejected = 0
  for (const { id, country, home, away, kickoff, status, score, updatedAt } of raw.matches) {
    if (status === 'final' || status === 'postponed') continue
    const match: Match = { id, at: updatedAt, home, away, kickoff }
    if (status === 'live' && score !== null) {
      match.score = score
    } else if (status !== 'scheduled') {
      rejected++
      continue
    }
    kept++
    const matches = byKey.get(country) ?? []
    matches.push(match)
    byKey.set(country, matches)
  }
  for (const matches of byKey.values()) matches.sort((a, b) => a.kickoff - b.kickoff || a.id - b.id)
  return { status: 'ok', kept, rejected, byKey }
}

function normaliseStock(raw: RawStock): Feed<Stock> {
  const byKey = new Map<string, Stock>()
  let kept = 0
  let rejected = 0
  for (const { city, updatedAt, levels } of raw.stores) {
    const available = new Map<string, number>()
    for (const { sku, qty, reserved } of levels) {
      if (qty < 0) {
        rejected++
        continue
      }
      kept++
      available.set(sku, Math.max(0, qty - (reserved ?? 0)))
    }
    const known = byKey.get(city)
    if (known === undefined || known.at < updatedAt) byKey.set(city, { at: updatedAt, available })
  }
  return { status: 'ok', kept, rejected, byKey }
}

function normalisePrices(raw: RawPrices): Feed<Map<string, Price>> {
  const byKey = new Map<string, Map<string, Price>>()
  let rejected = 0
  for (const { country, sku, cents, listCents, validUntil } of raw.prices) {
    if (cents <= 0) {
      rejected++
      continue
    }
    const price: Price = { cents, discountPct: 0, validUntil }
    if (listCents !== null && listCents > cents) {
      price.wasCents = listCents
      price.discountPct = Math.floor(((listCents - cents) * 100) / listCents)
    }
    const bySku = byKey.get(country) ?? new Map<string, Price>()
    byKey.set(country, bySku.set(sku, price))
  }
  return { status: 'ok', kept: raw.prices.length - rejected, rejected, byKey }
}

function decodeWeather(json: unknown): RawWeather {
  return {
    observations: list(object(json).observations, (item) => {
      const { city, at, code, tempDeci } = object(item)
      return { city: string(city), at: int(at), code: string(code), tempDeci: nullable(tempDeci, int) }
    }),
  }
}

function decodeFixtures(json: unknown): RawFixtures {
  return {
    matches: list(object(json).matches, (item) => {
      const match = object(item)
      return {
        id: int(match.id),
        country: string(match.country),
        home: string(match.home),
        away: string(match.away),
        kickoff: int(match.kickoff),
        status: string(match.status),
        score: nullable(match.score, decodeScore),
        updatedAt: int(match.updatedAt),
      }
    }),
  }
}

function decodeScore(json: unknown): Score {
  const { home, away } = object(json)
  return { home: int(home), away: int(away) }
}

function decodeStock(json: unknown): RawStock {
  return {
    stores: list(object(json).stores, (item) => {
      const { city, updatedAt, levels } = object(item)
      return { city: string(city), updatedAt: int(updatedAt), levels: list(levels, decodeLevel) }
    }),
  }
}

function decodeLevel(json: unknown): { sku: string; qty: number; reserved: number | null } {
  const { sku, qty, reserved } = object(json)
  return { sku: string(sku), qty: int(qty), reserved: nullable(reserved, int) }
}

function decodePrices(json: unknown): RawPrices {
  return {
    prices: list(object(json).prices, (item) => {
      const { country, sku, cents, listCents, validUntil } = object(item)
      return {
        country: string(country),
        sku: string(sku),
        cents: int(cents),
        listCents: nullable(listCents, int),
        validUntil: int(validUntil),
      }
    }),
  }
}

function object(json: unknown): Record<string, unknown> {
  if (typeof json !== 'object' || json === null || Array.isArray(json)) throw new TypeError('expected an object')
  return json as Record<string, unknown>
}

function list<T>(json: unknown, decode: (item: unknown) => T): T[] {
  if (!Array.isArray(json)) throw new TypeError('expected an array')
  return json.map((item) => decode(item))
}

function string(json: unknown): string {
  if (typeof json !== 'string') throw new TypeError('expected a string')
  return json
}

function int(json: unknown): number {
  if (!Number.isSafeInteger(json)) throw new TypeError('expected an integer')
  return json as number
}

function nullable<T>(json: unknown, decode: (json: unknown) => T): T | null {
  return json === null || json === undefined ? null : decode(json)
}
