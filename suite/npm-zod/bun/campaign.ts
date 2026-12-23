import { COUNTRIES, VENUES, WEEKDAYS } from '../ts/codes.ts'
import { type Issue, Part } from './part.ts'

const DAY_MS = 86_400_000
const CURRENCIES = ['EUR', 'GBP', 'SEK'] as const
const PACINGS = ['even', 'fast', 'late'] as const
/** Takes the same addresses as `z.email()`. */
const EMAIL = /^(?:[\w'+-]+\.)*[\w'+-]*[\w+-]@(?:[A-Za-z0-9][A-Za-z0-9-]*\.)+[A-Za-z]{2,}$/

/** Days are counted from 1970. */
type Flight = { start: number; end: number; isFlexible: boolean }
type Money = { cents: number; currency: (typeof CURRENCIES)[number] }
type Goal = { kind: 'impressions'; target: number } | { kind: 'share'; percent: number } | { kind: 'spots'; perHour: number; minGapSeconds: number }
type Creative =
  | { type: 'image'; id: string; width: number; height: number; seconds: number }
  | { type: 'video'; id: string; width: number; height: number; seconds: number; codecs: string[] }
  | { type: 'html'; id: string; markup: string; fallback: string | null }
type Targeting = {
  countries: (typeof COUNTRIES)[number][]
  venues: (typeof VENUES)[number][]
  hours: Partial<Record<(typeof WEEKDAYS)[number], [from: number, to: number][]>>
}
type LineItem = { id: number; creative: string; priceCents: number; weight: number; tags: string[] }
export type Campaign = {
  id: string
  name: string
  advertiser: { name: string; email: string; phone: string | undefined }
  flight: Flight
  budget: Money
  goal: Goal
  pacing: (typeof PACINGS)[number]
  targeting: Targeting
  creatives: Creative[]
  lineItems: LineItem[]
  notes: string | null | undefined
  days: number
}

function readName(part: Part): string {
  const name = part.text().trim()
  part.expectBetween(name.length, 3, 60)
  return name
}

function readTag(part: Part): string {
  const tag = part.text().trim().toLowerCase()
  part.expectBetween(tag.length, 1, 20)
  return tag
}

/** From `YYYY-MM-DD`. A day that does not exist is NaN. */
function readDay(part: Part): number {
  const text = part.text()
  const time = Date.parse(text)
  if (!Number.isNaN(time) && new Date(time).toISOString().slice(0, 10) === text) return time / DAY_MS
  part.report('invalid_format')
  return NaN
}

function readAdvertiser(advertiser: Part): Campaign['advertiser'] {
  advertiser.expectFields(['name', 'email', 'phone'])
  return {
    name: readName(advertiser.field('name')),
    email: advertiser.field('email').matching(EMAIL),
    phone: advertiser.field('phone').or(undefined, (phone) => phone.text()),
  }
}

function readFlight(flight: Part): Flight {
  flight.expectFields(['start', 'end', 'isFlexible'])
  const start = readDay(flight.field('start'))
  const endPart = flight.field('end')
  const end = readDay(endPart)
  // NaN is in no order, so an impossible day fails here too, as it does with Zod.
  if (!(start <= end)) endPart.report('custom')
  return { start, end, isFlexible: flight.field('isFlexible').or(false, (part) => part.boolean()) }
}

/** Whole cents in euro, or an amount as text with its currency. */
function readMoney(budget: Part): Money {
  return budget.either<Money>(
    (cents) => ({ cents: cents.integer(1), currency: 'EUR' }),
    (money) => {
      money.expectFields(['amount', 'currency'])
      const amount = money.field('amount').matching(/^[0-9]{1,9}\.[0-9]{2}$/)
      return { cents: Number(amount.replace('.', '')), currency: money.field('currency').oneOf(CURRENCIES) }
    },
  )
}

function readGoal(goal: Part): Goal {
  const kind = goal.variant('kind', ['impressions', 'share', 'spots'])
  switch (kind) {
    case 'impressions':
      goal.expectFields(['kind', 'target'])
      return { kind, target: goal.field('target').integer(1000) }
    case 'share':
      goal.expectFields(['kind', 'percent'])
      // Above 0, not from 0.
      return { kind, percent: goal.field('percent').number(Number.MIN_VALUE, 100) }
    case 'spots':
      goal.expectFields(['kind', 'perHour', 'minGapSeconds'])
      return { kind, perHour: goal.field('perHour').integer(1, 60), minGapSeconds: goal.field('minGapSeconds').or(60, (part) => part.integer(0)) }
  }
}

/** Two hours of a day, the first before the second. */
function readHours(hours: Part): [from: number, to: number] {
  const [first, second] = hours.items(2, 2)
  if (first === undefined || second === undefined) return [NaN, NaN]
  const from = first.integer(0, 23)
  const to = second.integer(1, 24)
  if (from >= to) hours.report('custom')
  return [from, to]
}

function readTargeting(targeting: Part): Targeting {
  targeting.expectFields(['countries', 'venues', 'hours'])
  const countries = targeting.field('countries').items(1).map((country) => country.oneOf(COUNTRIES))
  const venues = targeting.field('venues').or([...VENUES], (part) => part.items().map((venue) => venue.oneOf(VENUES)))
  const hours: Targeting['hours'] = {}
  const week = targeting.field('hours')
  if (week.value !== undefined) {
    week.expectFields(WEEKDAYS)
    for (const weekday of WEEKDAYS) {
      const day = week.field(weekday)
      if (day.value !== undefined) hours[weekday] = day.items().map(readHours)
    }
  }
  return { countries, venues, hours }
}

function readCreative(creative: Part): Creative {
  const type = creative.variant('type', ['image', 'video', 'html'])
  const id = creative.field('id').text()
  if (type === 'html') {
    creative.expectFields(['type', 'id', 'markup', 'fallback'])
    const fallback = creative.field('fallback')
    return { type, id, markup: creative.field('markup').text(2000), fallback: fallback.value === null ? null : fallback.text() }
  }
  const width = creative.field('width').integer(1)
  const height = creative.field('height').integer(1)
  const seconds = creative.field('seconds')
  if (type === 'image') {
    creative.expectFields(['type', 'id', 'width', 'height', 'seconds'])
    return { type, id, width, height, seconds: seconds.or(10, (part) => part.integer(1, 60)) }
  }
  creative.expectFields(['type', 'id', 'width', 'height', 'seconds', 'codecs'])
  return { type, id, width, height, seconds: seconds.integer(1, 60), codecs: creative.field('codecs').items(1).map((codec) => codec.text()) }
}

function readLineItem(item: Part, creatives: Set<string>): LineItem {
  item.expectFields(['id', 'creative', 'priceCents', 'weight', 'tags'])
  const creativePart = item.field('creative')
  const creative = creativePart.text()
  if (!creatives.has(creative)) creativePart.report('custom')
  return {
    id: item.field('id').integer(1),
    creative,
    priceCents: item.field('priceCents').either(
      (cents) => cents.integer(1),
      (text) => Number(text.matching(/^[0-9]{1,9}$/)),
    ),
    weight: item.field('weight').or(1, (weight) => weight.number(0, 1)),
    tags: item.field('tags').or([], (tags) => tags.items(0, 10).map(readTag)),
  }
}

function read(campaign: Part): Campaign {
  campaign.expectFields(['id', 'name', 'advertiser', 'flight', 'budget', 'goal', 'pacing', 'targeting', 'creatives', 'lineItems', 'notes'])
  const flight = readFlight(campaign.field('flight'))
  const creatives = campaign.field('creatives').items(1).map(readCreative)
  const creativeIds = new Set(creatives.map(({ id }) => id))
  const notes = campaign.field('notes')
  return {
    id: campaign.field('id').matching(/^CMP-[0-9]{6}$/),
    name: readName(campaign.field('name')),
    advertiser: readAdvertiser(campaign.field('advertiser')),
    flight,
    budget: readMoney(campaign.field('budget')),
    goal: readGoal(campaign.field('goal')),
    pacing: campaign.field('pacing').or('even', (pacing) => pacing.oneOf(PACINGS)),
    targeting: readTargeting(campaign.field('targeting')),
    creatives,
    lineItems: campaign.field('lineItems').items(1).map((item) => readLineItem(item, creativeIds)),
    notes: notes.value === null ? null : notes.or(undefined, (part) => part.text(200)),
    days: flight.end - flight.start + 1,
  }
}

/** The campaign in a document, or everything that is wrong with it. */
export function readCampaign(document: unknown): { isValid: true; campaign: Campaign } | { isValid: false; issues: Issue[] } {
  const issues: Issue[] = []
  const campaign = read(new Part(document, issues))
  return issues.length === 0 ? { isValid: true, campaign } : { isValid: false, issues }
}
