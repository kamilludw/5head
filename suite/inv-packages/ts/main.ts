import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CITY_COUNT, type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'

const SEGMENTS_PER_CITY = 20
const SEGMENTS = CITY_COUNT * SEGMENTS_PER_CITY

/** What a package can be built from: a screen, its weekly price and the segments it reaches. */
type Offer = { screen: Screen; costCents: number; segments: number[] }

type Brief = {
  budgetCents: number
  maxPerCity: number
  category: number
  excludedVenue: string
  /** What reaching each segment is worth to this advertiser. */
  segmentValues: number[]
}

type Package = { screenIds: number[]; costCents: number; value: number; segmentsCovered: number; evaluations: number }

/** `value` was right when `round` screens had been chosen, and can only have fallen since. */
type Candidate = { offer: Offer; value: number; round: number }

function isBetter(a: Candidate, b: Candidate): boolean {
  const left = a.value * b.offer.costCents
  const right = b.value * a.offer.costCents
  return left !== right ? left > right : a.offer.screen.id < b.offer.screen.id
}

/** A binary heap with the best candidate on top. */
class CandidateHeap {
  private readonly items: Candidate[]

  constructor(items: Candidate[]) {
    this.items = items
    for (let i = (items.length >> 1) - 1; i >= 0; i--) this.siftDown(i)
  }

  push(item: Candidate): void {
    const { items } = this
    let i = items.length
    items.push(item)
    while (i > 0) {
      const parent = (i - 1) >> 1
      if (!isBetter(item, items[parent]!)) break
      items[i] = items[parent]!
      i = parent
    }
    items[i] = item
  }

  pop(): Candidate | undefined {
    const { items } = this
    const top = items[0]
    const last = items.pop()
    if (last !== undefined && items.length > 0) {
      items[0] = last
      this.siftDown(0)
    }
    return top
  }

  private siftDown(start: number): void {
    const { items } = this
    const item = items[start]!
    let i = start
    while (true) {
      let child = 2 * i + 1
      if (child >= items.length) break
      if (child + 1 < items.length && isBetter(items[child + 1]!, items[child]!)) child++
      if (!isBetter(items[child]!, item)) break
      items[i] = items[child]!
      i = child
    }
    items[i] = item
  }
}

function makeOffers(pool: Screen[]): Offer[] {
  const cities = new Map<string, number>()
  return pool.map((screen) => {
    const city = cities.get(screen.city) ?? cities.size
    cities.set(screen.city, city)
    const rng = new Rng(screen.id)
    const segments = new Set<number>()
    for (let n = 0; n < 12; n++) segments.add(city * SEGMENTS_PER_CITY + rng.below(SEGMENTS_PER_CITY))
    const travellers = 24 + rng.below(24)
    for (let n = 0; n < travellers; n++) {
      const u = rng.float()
      segments.add(Math.floor(u * u * SEGMENTS))
    }
    return {
      screen,
      costCents: 1 + Math.floor((screen.floorCents * screen.weeklyImpressions) / 1000),
      segments: [...segments].sort((a, b) => a - b),
    }
  })
}

function drawBrief(rng: Rng, people: number[]): Brief {
  return {
    budgetCents: (5 + rng.below(60)) * 5_000,
    maxPerCity: 2 + rng.below(8),
    category: rng.below(24),
    excludedVenue: VENUES[rng.below(16)]!,
    segmentValues: people.map((n) => n * rng.below(4)),
  }
}

function valueOf(offer: Offer, segmentValues: number[]): number {
  let value = 0
  for (const segment of offer.segments) value += segmentValues[segment]!
  return value
}

function buildPackage(brief: Brief, offers: Offer[]): Package {
  const uncovered = [...brief.segmentValues]
  const candidates = offers
    .filter(({ screen }) => ((screen.blockedCategories >>> brief.category) & 1) === 0 && screen.venue !== brief.excludedVenue)
    .map((offer) => ({ offer, value: valueOf(offer, uncovered), round: 0 }))
  const heap = new CandidateHeap(candidates)
  const chosenPerCity = new Map<string, number>()
  const result: Package = { screenIds: [], costCents: 0, value: 0, segmentsCovered: 0, evaluations: 0 }

  for (let best = heap.pop(); best !== undefined; best = heap.pop()) {
    const { offer, value, round } = best
    const { screen, costCents, segments } = offer
    const inCity = chosenPerCity.get(screen.city) ?? 0
    if (result.costCents + costCents > brief.budgetCents || inCity >= brief.maxPerCity) continue
    if (round < result.screenIds.length) {
      const fresh = valueOf(offer, uncovered)
      result.evaluations++
      if (fresh > 0) heap.push({ offer, value: fresh, round: result.screenIds.length })
      continue
    }
    result.screenIds.push(screen.id)
    result.costCents += costCents
    result.value += value
    chosenPerCity.set(screen.city, inCity + 1)
    for (const segment of segments) {
      if (uncovered[segment]! > 0) result.segmentsCovered++
      uncovered[segment] = 0
    }
  }
  return result
}

const offers = makeOffers(makePool(5_000, 3))
const peopleRng = new Rng(3)
const people = Array.from({ length: SEGMENTS }, () => 200 + peopleRng.below(5000))

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < 24; n++) {
    const result = buildPackage(drawBrief(rng, people), offers)
    for (const id of result.screenIds) hash.add(id)
    hash.add(result.costCents)
    hash.add(result.value)
    hash.add(result.segmentsCovered)
    hash.add(result.evaluations)
  }
  return hash.value
})
