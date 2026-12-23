import type { Screen } from '../../lib/ts/pool.ts'
import type { Feeds, Match, Price, Sky, Weather } from './feeds.ts'

type Condition =
  | { kind: 'sky'; any: Sky[] }
  | { kind: 'temperature'; from: number; to: number }
  | { kind: 'match-live' }
  | { kind: 'match-soon' }
  | { kind: 'stock'; atLeast: number }
  | { kind: 'discount'; atLeastPct: number }
  | { kind: 'hours'; from: number; to: number }
  | { kind: 'venue'; any: string[] }

type Variant = { id: string; when: Condition[] }

type Campaign = {
  id: string
  sku: string
  /** Seconds. */
  maxAge: { weather: number; fixtures: number; stock: number }
  /** In order of preference; the last one has no conditions. */
  variants: Variant[]
}

export type Decision = {
  screen: string
  campaign: string
  variant: string
  rank: number
  show: {
    city: string
    sky?: Sky
    tempDeci?: number
    match?: string
    available?: number
    cents?: number
    wasCents?: number
  }
  stale: string[]
  until: number
}

export const CAMPAIGNS: Campaign[] = [
  {
    id: 'rainwear',
    sku: 'umbrella',
    maxAge: { weather: 3600, fixtures: 900, stock: 7200 },
    variants: [
      { id: 'rain-deal', when: [{ kind: 'sky', any: ['rain', 'snow'] }, { kind: 'stock', atLeast: 5 }, { kind: 'discount', atLeastPct: 20 }] },
      { id: 'rain-nearby', when: [{ kind: 'sky', any: ['rain', 'snow'] }, { kind: 'stock', atLeast: 1 }] },
      { id: 'grey-commute', when: [{ kind: 'sky', any: ['cloud', 'fog'] }, { kind: 'venue', any: ['bus_shelter', 'metro', 'rail', 'street'] }] },
      { id: 'dry-deal', when: [{ kind: 'discount', atLeastPct: 30 }] },
      { id: 'cold-snap', when: [{ kind: 'temperature', from: -600, to: 50 }] },
      { id: 'brand', when: [] },
    ],
  },
  {
    id: 'cold-drinks',
    sku: 'lemonade',
    maxAge: { weather: 5400, fixtures: 600, stock: 3600 },
    variants: [
      { id: 'heatwave', when: [{ kind: 'temperature', from: 280, to: 600 }, { kind: 'stock', atLeast: 10 }] },
      { id: 'sunny-match', when: [{ kind: 'sky', any: ['sun'] }, { kind: 'match-live' }] },
      { id: 'warm-deal', when: [{ kind: 'temperature', from: 200, to: 600 }, { kind: 'discount', atLeastPct: 15 }] },
      { id: 'evening', when: [{ kind: 'hours', from: 17, to: 23 }, { kind: 'venue', any: ['cinema', 'mall', 'pub', 'stadium'] }] },
      { id: 'in-stock', when: [{ kind: 'stock', atLeast: 20 }] },
      { id: 'brand', when: [] },
    ],
  },
  {
    id: 'match-day',
    sku: 'scarf',
    maxAge: { weather: 7200, fixtures: 1800, stock: 7200 },
    variants: [
      { id: 'live-score', when: [{ kind: 'match-live' }, { kind: 'venue', any: ['gym', 'metro', 'pub', 'stadium', 'street'] }] },
      { id: 'kick-off-soon', when: [{ kind: 'match-soon' }, { kind: 'stock', atLeast: 1 }] },
      { id: 'cold-stand', when: [{ kind: 'temperature', from: -600, to: 80 }, { kind: 'stock', atLeast: 1 }] },
      { id: 'after-work', when: [{ kind: 'hours', from: 16, to: 20 }, { kind: 'discount', atLeastPct: 10 }] },
      { id: 'brand', when: [] },
    ],
  },
  {
    id: 'coffee',
    sku: 'flat-white',
    maxAge: { weather: 1800, fixtures: 1200, stock: 5400 },
    variants: [
      { id: 'frosty', when: [{ kind: 'temperature', from: -600, to: 30 }, { kind: 'hours', from: 5, to: 20 }] },
      { id: 'rainy-break', when: [{ kind: 'sky', any: ['rain', 'fog'] }, { kind: 'venue', any: ['office', 'retail', 'university'] }] },
      { id: 'half-time', when: [{ kind: 'match-live' }, { kind: 'venue', any: ['pub', 'stadium'] }] },
      { id: 'offer', when: [{ kind: 'discount', atLeastPct: 25 }, { kind: 'stock', atLeast: 1 }] },
      { id: 'morning', when: [{ kind: 'hours', from: 5, to: 11 }] },
      { id: 'brand', when: [] },
    ],
  },
]

const HOUR = 3600
const SOON = 4 * HOUR
/** Hours ahead of UTC, where that is not 1. */
const UTC_OFFSETS = new Map([['EE', 2], ['FI', 2], ['GB', 0], ['IE', 0]])

/** What a rule may look at, with stale data already gone. */
type Live = {
  now: number
  hour: number
  venue: string
  weather?: Weather
  match?: Match
  available?: number
  price?: Price
}

/** Rejects expired data, and keeps what expired and when the rest will. */
class Freshness {
  readonly stale: string[] = []
  until: number
  private readonly now: number

  constructor(now: number) {
    this.now = now
    this.until = (Math.floor(now / HOUR) + 1) * HOUR
  }

  accept(feed: string, expires: number): boolean {
    if (expires <= this.now) {
      this.stale.push(feed)
      return false
    }
    this.until = Math.min(this.until, expires)
    return true
  }
}

export function decide(screen: Screen, campaign: Campaign, feeds: Feeds, now: number): Decision {
  const fresh = new Freshness(now)
  const live = lookUp(screen, campaign, feeds, now, fresh)
  const rank = campaign.variants.findIndex((variant) => variant.when.every((condition) => holds(condition, live)))
  return {
    screen: screen.code,
    campaign: campaign.id,
    variant: campaign.variants[rank]!.id,
    rank,
    show: {
      city: screen.city,
      sky: live.weather?.sky,
      tempDeci: live.weather?.tempDeci,
      match: live.match && describe(live.match),
      available: live.available,
      cents: live.price?.cents,
      wasCents: live.price?.wasCents,
    },
    stale: fresh.stale,
    until: fresh.until,
  }
}

function lookUp({ city, country, venue }: Screen, campaign: Campaign, feeds: Feeds, now: number, fresh: Freshness): Live {
  const { sku, maxAge } = campaign
  const live: Live = { now, hour: Math.floor(now / HOUR + (UTC_OFFSETS.get(country) ?? 1)) % 24, venue }
  const weather = feeds.weather.byKey.get(city)
  if (weather !== undefined && fresh.accept('weather', weather.at + maxAge.weather)) live.weather = weather
  const match = currentMatch(feeds.fixtures.byKey.get(country) ?? [], now)
  if (match !== undefined && fresh.accept('fixtures', match.at + maxAge.fixtures)) live.match = match
  const stock = feeds.stock.byKey.get(city)
  if (stock !== undefined && fresh.accept('stock', stock.at + maxAge.stock)) live.available = stock.available.get(sku)
  const price = feeds.prices.byKey.get(country)?.get(sku)
  if (price !== undefined && fresh.accept('prices', price.validUntil)) live.price = price
  return live
}

function currentMatch(matches: Match[], now: number): Match | undefined {
  return matches.find((m) => m.score !== undefined) ?? matches.find((m) => m.kickoff > now)
}

function holds(condition: Condition, live: Live): boolean {
  switch (condition.kind) {
    case 'sky':
      return live.weather !== undefined && condition.any.includes(live.weather.sky)
    case 'temperature':
      return live.weather !== undefined && live.weather.tempDeci >= condition.from && live.weather.tempDeci < condition.to
    case 'match-live':
      return live.match?.score !== undefined
    case 'match-soon':
      return live.match !== undefined && live.match.score === undefined && live.match.kickoff - live.now <= SOON
    case 'stock':
      return live.available !== undefined && live.available >= condition.atLeast
    case 'discount':
      return live.price !== undefined && live.price.discountPct >= condition.atLeastPct
    case 'hours':
      return live.hour >= condition.from && live.hour < condition.to
    case 'venue':
      return condition.any.includes(live.venue)
  }
}

function describe({ home, away, score }: Match): string {
  return score === undefined ? `${home} v ${away}` : `${home} ${score.home}–${score.away} ${away}`
}
