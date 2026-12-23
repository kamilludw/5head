import type { Rng } from '../../lib/ts/bench.ts'
import { COUNTRIES, VENUES, WEEKDAYS } from './codes.ts'
import type { CampaignDocument } from './schema.ts'

const DAY_MS = 86_400_000
const ADVERTISERS = ['Burger Barn', 'City Theatre', 'Fjord Water', 'Lumen Energy', 'Nordic Air', 'Oak Bank', 'Pixel Phones', 'Swift Parcels', 'Tiger Cola', 'Vela Optics']
const SEASONS = ['Spring', 'Summer', 'Autumn', 'Winter']
const TAGS = ['Premium', ' roadside', 'indoor', 'NIGHT', 'weekend ', 'Launch']

function pick<T>(rng: Rng, from: readonly T[]): T {
  return from[rng.below(from.length)]!
}

function list<T>(length: number, make: (index: number) => T): T[] {
  return Array.from({ length }, (_, index) => make(index))
}

function formatDay(day: number): string {
  return new Date(day * DAY_MS).toISOString().slice(0, 10)
}

function makeGoal(rng: Rng): CampaignDocument['goal'] {
  switch (rng.below(3)) {
    case 0:
      return { kind: 'impressions', target: 1000 + rng.below(900_000) }
    case 1:
      return { kind: 'share', percent: (1 + rng.below(200)) / 2 }
    default:
      return { kind: 'spots', perHour: 1 + rng.below(30), ...(rng.below(2) === 0 && { minGapSeconds: rng.below(300) }) }
  }
}

function makeCreative(rng: Rng, id: string): CampaignDocument['creatives'][number] {
  switch (rng.below(3)) {
    case 0:
      return { type: 'image', id, width: 1080, height: 1920, ...(rng.below(2) === 0 && { seconds: 5 + rng.below(20) }) }
    case 1:
      return { type: 'video', id, width: 1920, height: 1080, seconds: 5 + rng.below(40), codecs: ['avc1', 'hvc1'].slice(rng.below(2)) }
    default:
      return { type: 'html', id, markup: `<h1>${pick(rng, ADVERTISERS)} ${rng.below(1000)}</h1>`, fallback: rng.below(2) === 0 ? null : 'cr-1' }
  }
}

function makeHours(rng: Rng): CampaignDocument['targeting']['hours'] {
  const days = WEEKDAYS.filter(() => rng.below(2) === 0)
  return Object.fromEntries(days.map((day) => [day, list(1 + rng.below(2), (n) => [n * 12 + rng.below(6), n * 12 + 6 + rng.below(6)])]))
}

/** A document without mistakes. */
export function makeDocument(rng: Rng, n: number): CampaignDocument {
  const advertiser = pick(rng, ADVERTISERS)
  const start = 20_700 + rng.below(700)
  const euros = 100 + rng.below(90_000)
  const creatives = list(1 + rng.below(4), (c) => makeCreative(rng, `cr-${c + 1}`))
  return {
    id: `CMP-${String(n).padStart(6, '0')}`,
    name: `${pick(rng, [' ', ''])}${pick(rng, SEASONS)} launch ${rng.below(100)}${pick(rng, ['  ', ''])}`,
    advertiser: {
      name: advertiser,
      email: `${advertiser.toLowerCase().replace(' ', '.')}@example.com`,
      ...(rng.below(3) === 0 && { phone: `+00 ${100_000 + rng.below(900_000)}` }),
    },
    flight: { start: formatDay(start), end: formatDay(start + rng.below(60)), ...(rng.below(4) === 0 && { isFlexible: true }) },
    budget: rng.below(2) === 0 ? euros * 100 : { amount: `${euros}.${10 + rng.below(90)}`, currency: pick(rng, ['EUR', 'GBP', 'SEK']) },
    goal: makeGoal(rng),
    ...(rng.below(2) === 0 && { pacing: pick(rng, ['even', 'fast', 'late']) }),
    targeting: {
      countries: list(1 + rng.below(3), () => pick(rng, COUNTRIES)),
      ...(rng.below(2) === 0 && { venues: list(1 + rng.below(4), () => pick(rng, VENUES)) }),
      ...(rng.below(2) === 0 && { hours: makeHours(rng) }),
    },
    creatives,
    lineItems: list(1 + rng.below(6), (l) => ({
      id: l + 1,
      creative: pick(rng, creatives).id,
      priceCents: rng.below(3) === 0 ? String(50 + rng.below(3000)) : 50 + rng.below(3000),
      ...(rng.below(2) === 0 && { weight: rng.below(101) / 100 }),
      ...(rng.below(2) === 0 && { tags: list(rng.below(4), () => pick(rng, TAGS)) }),
    })),
    ...(rng.below(3) === 0 && { notes: rng.below(2) === 0 ? null : `Call ${pick(rng, ADVERTISERS)} first` }),
  }
}

/** The document with one mistake in it. */
export function spoil(rng: Rng, document: CampaignDocument): unknown {
  const { advertiser, flight, targeting, creatives, lineItems } = document
  switch (rng.below(14)) {
    case 0:
      return { ...document, advertiser: undefined }
    case 1:
      return { ...document, name: rng.below(1000) }
    case 2:
      return { ...document, advertiser: { ...advertiser, email: 'nobody at example.com' } }
    case 3:
      return { ...document, flight: { ...flight, end: '2027-02-30' } }
    case 4:
      return { ...document, flight: { ...flight, start: '2029-01-01' } }
    case 5:
      return { ...document, goal: { kind: 'clicks', target: 5000 } }
    case 6:
      return { ...document, goal: { kind: 'share', percent: 101 + rng.below(50) } }
    case 7:
      return { ...document, targeting: { ...targeting, countries: [...targeting.countries, 'XX'] } }
    case 8:
      return { ...document, targeting: { ...targeting, hours: { fri: [[18, 9]] } } }
    case 9:
      return { ...document, creatives: [...creatives, { type: 'video', id: 'cr-9', width: 0, height: '1080', seconds: 300, codecs: [] }] }
    case 10:
      return { ...document, lineItems: lineItems.map((item, n) => (n === 0 ? { ...item, creative: 'cr-7' } : item)) }
    case 11:
      return { ...document, lineItems: [] }
    case 12:
      return { ...document, budget: { amount: '12,50', currency: 'EUR' } }
    default:
      return { ...document, colour: 'red' }
  }
}
