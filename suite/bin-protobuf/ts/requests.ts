import type { Hash, Rng } from '../../lib/ts/bench.ts'
import type { Screen as PoolScreen } from '../../lib/ts/pool.ts'

export const REQUESTS = 2048
export const PER_ITERATION = 16_000
export const NOW_US = 1_798_000_000_000_000
const PLACES = ['', 'Main hall', 'Café am Bahnhof', 'Østre gate', '駅前 2番', 'Rooftop 🌇 west']

export type Request = {
  id: string
  receivedUs: number
  test: boolean
  screen: Screen
  spots: Spot[]
  blockedCategories: number[]
  blockedDomains: string[]
}
export type Screen = {
  code: string
  place: string
  latMicro: number
  lonMicro: number
  width: number
  height: number
  token: Uint8Array
}
export type Spot = { id: number; floor: number; impressions: number; durationsMs: number[]; deals: Deal[] }
export type Deal = { id: string; price: number; balanceMicros: number }
/** What the reader does not know yet. */
export type Trace = { session: number; shard: number; origin: string }

export function emptyScreen(): Screen {
  return { code: '', place: '', latMicro: 0, lonMicro: 0, width: 0, height: 0, token: new Uint8Array() }
}

function repeat<T>(count: number, make: (n: number) => T): T[] {
  return Array.from({ length: count }, (_, n) => make(n))
}

function hex(n: number): string {
  return n.toString(16).padStart(8, '0')
}

function makeSpot(rng: Rng, id: number): Spot {
  return {
    id,
    floor: rng.below(2000) / 100,
    impressions: 1 + rng.float() * 40,
    durationsMs: repeat(1 + rng.below(4), () => 1000 * (5 + rng.below(26))),
    deals: repeat(rng.below(4), () => ({
      id: `deal-${rng.below(100_000)}`,
      price: rng.below(5000) / 100,
      balanceMicros: Math.floor((rng.float() - 0.5) * 2 ** 50),
    })),
  }
}

export function makeRequest(rng: Rng, screen: PoolScreen): Request {
  return {
    id: `${hex(rng.next())}-${hex(rng.next())}`,
    receivedUs: 0,
    test: rng.below(10) === 0,
    screen: {
      code: screen.code,
      place: PLACES[rng.below(PLACES.length)]!,
      latMicro: Math.floor(screen.lat * 1_000_000),
      lonMicro: Math.floor(screen.lon * 1_000_000),
      width: screen.width,
      height: screen.height,
      token: Uint8Array.from({ length: 16 }, () => rng.below(256)),
    },
    spots: repeat(1 + rng.below(3), (n) => makeSpot(rng, n + 1)),
    blockedCategories: repeat(rng.below(20), () => rng.below(1000)),
    blockedDomains: repeat(rng.below(6), () => `brand${rng.below(500)}.example`),
  }
}

export function makeTrace(rng: Rng): Trace {
  return { session: Math.floor(rng.float() * 2 ** 52), shard: rng.below(64), origin: `edge-${rng.below(40)}` }
}

export function hashRequest(hash: Hash, request: Request, withText: boolean): void {
  const { screen } = request
  hash.addFloat(request.receivedUs)
  hash.add(request.test ? 1 : 0)
  for (const n of [screen.latMicro, screen.lonMicro, screen.width, screen.height]) hash.add(n)
  hash.add(request.spots.length)
  for (const spot of request.spots) {
    hash.add(spot.id)
    hash.addFloat(spot.floor)
    hash.addFloat(spot.impressions)
    hash.add(spot.durationsMs.length)
    for (const duration of spot.durationsMs) hash.add(duration)
    hash.add(spot.deals.length)
    for (const deal of spot.deals) {
      hash.addFloat(deal.price)
      hash.addFloat(deal.balanceMicros)
      if (withText) hash.addString(deal.id)
    }
  }
  hash.add(request.blockedCategories.length)
  for (const category of request.blockedCategories) hash.add(category)
  hash.add(request.blockedDomains.length)
  if (withText) {
    for (const text of [request.id, screen.code, screen.place, ...request.blockedDomains]) hash.addString(text)
    hash.addBytes(screen.token)
  }
}
