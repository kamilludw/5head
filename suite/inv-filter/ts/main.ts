import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, TAGS, VENUES, makePool } from '../../lib/ts/pool.ts'

type Query = {
  country: string
  venueA: string
  venueB: string
  category: number
  maxFloor: number
  minImpressions: number
  tag: string
  portrait: boolean
  page: number
}

function drawQuery(rng: Rng): Query {
  return {
    country: COUNTRIES[rng.below(12)]!,
    venueA: VENUES[rng.below(16)]!,
    venueB: VENUES[rng.below(16)]!,
    category: rng.below(24),
    maxFloor: 500 + rng.below(1500),
    minImpressions: rng.below(100_000),
    tag: TAGS[rng.below(32)]!,
    portrait: rng.below(2) === 1,
    page: rng.below(5),
  }
}

function matches(s: Screen, q: Query): boolean {
  return (
    s.country !== q.country &&
    s.venue !== q.venueA &&
    s.venue !== q.venueB &&
    ((s.blockedCategories >>> q.category) & 1) === 0 &&
    s.floorCents <= q.maxFloor &&
    s.weeklyImpressions >= q.minImpressions &&
    !s.tags.includes(q.tag) &&
    (!q.portrait || s.height > s.width)
  )
}

function count(facet: Map<string, number>, key: string): void {
  facet.set(key, (facet.get(key) ?? 0) + 1)
}

function hashFacet(hash: Hash, facet: Map<string, number>): void {
  for (const key of [...facet.keys()].sort()) {
    hash.addString(key)
    hash.add(facet.get(key)!)
  }
}

const pool = makePool(50_000, 1)

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < 10; n++) {
    const query = drawQuery(rng)
    const found = pool.filter((s) => matches(s, query))
    const countries = new Map<string, number>()
    const venues = new Map<string, number>()
    const cities = new Map<string, number>()
    for (const s of found) {
      count(countries, s.country)
      count(venues, s.venue)
      count(cities, s.city)
    }
    found.sort((a, b) => b.weeklyImpressions - a.weeklyImpressions || a.id - b.id)

    hash.add(found.length)
    for (const facet of [countries, venues, cities]) hashFacet(hash, facet)
    for (const s of found.slice(query.page * 50, query.page * 50 + 50)) hash.add(s.id)
  }
  return hash.value
})
