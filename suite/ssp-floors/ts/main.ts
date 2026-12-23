import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { exp } from '../../lib/ts/math.ts'
import { COUNTRIES, VENUES } from '../../lib/ts/pool.ts'

const DAYS = 28
const AUCTIONS_PER_DAY = 10_000
const BLOCKS = 6

type Auction = {
  country: string
  venue: string
  block: number
  floorCents: number
  /** 0 if nobody bid. */
  highest: number
  /** 0 if fewer than two bid. */
  second: number
}

type Segment = { highest: number[]; second: number[] }
type Floor = { key: string; auctions: number; cents: number; expected: number }

type Takings = { sold: number; cents: number }
/** `levels[n]` counts the auctions whose floor came from the n-th of their segments. */
type Replay = { auctions: number; learnt: Takings; old: Takings; levels: number[] }

// --- Learning

/** The segments of an auction, from fine to coarse. */
function keysOf({ country, venue, block }: Auction): string[] {
  return [`${country}|${venue}|${block}`, `${country}|${venue}`, country, 'all']
}

function groupBySegment(days: Auction[][]): Map<string, Segment> {
  const segments = new Map<string, Segment>()
  for (const auctions of days) {
    for (const auction of auctions) {
      if (auction.highest === 0) continue
      for (const key of keysOf(auction)) {
        let segment = segments.get(key)
        if (segment === undefined) {
          segment = { highest: [], second: [] }
          segments.set(key, segment)
        }
        segment.highest.push(auction.highest)
        segment.second.push(auction.second)
      }
    }
  }
  return segments
}

/** The floor that would have earned the most. */
function bestFloor(key: string, { highest, second }: Segment): Floor {
  highest.sort((a, b) => b - a)
  second.sort((a, b) => b - a)
  let best = 0
  let cents = 0
  let paidSecond = 0
  let secondSum = 0
  for (const [n, floor] of highest.entries()) {
    while (paidSecond < second.length && second[paidSecond]! >= floor) secondSum += second[paidSecond++]!
    // Among equal bids only the last counts every sale; those before it come out lower and do no harm.
    const revenue = secondSum + floor * (n + 1 - paidSecond)
    if (revenue >= best) {
      best = revenue
      cents = floor
    }
  }
  return { key, auctions: highest.length, cents, expected: best / highest.length }
}

function learn(segments: Map<string, Segment>, least: number): Map<string, Floor> {
  const floors = new Map<string, Floor>()
  for (const [key, segment] of segments) {
    if (segment.highest.length >= least) floors.set(key, bestFloor(key, segment))
  }
  return floors
}

// --- Replaying

function sell(takings: Takings, { highest, second }: Auction, floor: number): void {
  if (highest < floor) return
  takings.sold++
  takings.cents += Math.max(second, floor)
}

function replay(auctions: Auction[], floors: Map<string, Floor>): Map<string, Replay> {
  const replays = new Map(
    COUNTRIES.map((country): [string, Replay] => [
      country,
      { auctions: 0, learnt: { sold: 0, cents: 0 }, old: { sold: 0, cents: 0 }, levels: [0, 0, 0, 0] },
    ]),
  )
  for (const auction of auctions) {
    const country = replays.get(auction.country)!
    let { floorCents } = auction
    for (const [level, key] of keysOf(auction).entries()) {
      const floor = floors.get(key)
      if (floor === undefined) continue
      country.levels[level]!++
      floorCents = floor.cents
      break
    }
    country.auctions++
    sell(country.learnt, auction, floorCents)
    sell(country.old, auction, auction.floorCents)
  }
  return replays
}

// --- Setup

function drawHistory(): Auction[][] {
  const rng = new Rng(91)
  const countryWorth = COUNTRIES.map(() => 80 + rng.below(240))
  const venueWorth = VENUES.map(() => 0.5 + rng.float())
  const blockWorth = Array.from({ length: BLOCKS }, () => 0.6 + rng.float() * 0.8)

  const drawAuction = (day: number): Auction => {
    const u = rng.float()
    const country = Math.floor(u * u * COUNTRIES.length)
    const v = rng.float()
    const venue = Math.floor(v * v * VENUES.length)
    const block = rng.below(BLOCKS)
    const floorCents = 30 + rng.below(100)
    const worth = countryWorth[country]! * venueWorth[venue]! * blockWorth[block]! * (1 + 0.01 * day)
    let highest = 0
    let second = 0
    for (let bidders = rng.below(7); bidders > 0; bidders--) {
      const z = (rng.float() + rng.float() + rng.float() + rng.float() - 2) * 0.9
      const bid = Math.floor(worth * exp(z))
      if (bid > highest) {
        second = highest
        highest = bid
      } else if (bid > second) {
        second = bid
      }
    }
    return { country: COUNTRIES[country]!, venue: VENUES[venue]!, block, floorCents, highest, second }
  }
  return Array.from({ length: DAYS }, (_, day) => Array.from({ length: AUCTIONS_PER_DAY }, () => drawAuction(day)))
}

const history = drawHistory()

run((i) => {
  const rng = new Rng(i)
  const day = 14 + rng.below(14)
  const learningDays = 7 + rng.below(8)
  const least = 60 + rng.below(240)
  const segments = groupBySegment(history.slice(day - learningDays, day))
  const floors = learn(segments, least)
  const hash = new Hash()
  hash.add(segments.size)
  hash.add(floors.size)
  for (const { key, auctions, cents, expected } of [...floors.values()].sort((a, b) => (a.key < b.key ? -1 : 1))) {
    hash.addString(key)
    hash.add(auctions)
    hash.add(cents)
    hash.addFloat(expected)
  }
  for (const { auctions, learnt, old, levels } of replay(history[day]!, floors).values()) {
    for (const n of [auctions, learnt.sold, learnt.cents, old.sold, old.cents, ...levels]) hash.add(n)
    hash.addFloat(old.cents === 0 ? 0 : learnt.cents / old.cents - 1)
  }
  return hash.value
})
