import type { Hash } from '../../lib/ts/bench.ts'
import { WEEKDAYS } from './codes.ts'
import type { Campaign } from './schema.ts'

function hashGoal(hash: Hash, goal: Campaign['goal']): void {
  hash.addString(goal.kind)
  switch (goal.kind) {
    case 'impressions':
      return hash.add(goal.target)
    case 'share':
      return hash.addFloat(goal.percent)
    case 'spots':
      hash.add(goal.perHour)
      return hash.add(goal.minGapSeconds)
  }
}

function hashCreative(hash: Hash, creative: Campaign['creatives'][number]): void {
  hash.addString(creative.type)
  hash.addString(creative.id)
  if (creative.type === 'html') {
    hash.addString(creative.markup)
    hash.addString(creative.fallback ?? '')
    return
  }
  for (const n of [creative.width, creative.height, creative.seconds]) hash.add(n)
  if (creative.type === 'video') for (const codec of creative.codecs) hash.addString(codec)
}

export function hashCampaign(hash: Hash, campaign: Campaign): void {
  const { id, name, advertiser, flight, budget, goal, pacing, targeting, creatives, lineItems, notes, days } = campaign
  for (const text of [id, name, advertiser.name, advertiser.email, advertiser.phone ?? '', budget.currency, pacing, notes ?? '']) hash.addString(text)
  for (const n of [flight.start, flight.end, flight.isFlexible ? 1 : 0, days, budget.cents]) hash.add(n)
  hashGoal(hash, goal)
  for (const code of [...targeting.countries, ...targeting.venues]) hash.addString(code)
  for (const day of WEEKDAYS) {
    for (const [from, to] of targeting.hours[day] ?? []) hash.add(from * 100 + to)
  }
  for (const creative of creatives) hashCreative(hash, creative)
  for (const item of lineItems) {
    hash.add(item.id)
    hash.addString(item.creative)
    hash.add(item.priceCents)
    hash.addFloat(item.weight)
    for (const tag of item.tags) hash.addString(tag)
  }
}
