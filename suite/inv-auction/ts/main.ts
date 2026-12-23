import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, TAGS, VENUES, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const REQUESTS_PER_DAY = 60_000
const SECONDS_PER_DAY = 86_400
const PACING_INTERVAL = 900
/** A pacing rate is out of this many. */
const FULL_RATE = 1000
/** How many plays on a screen keep a competitor away. */
const SEPARATION = 3

/** A screen with what to expect in each hour of the week. */
type Site = { screen: Screen; hourly: Int32Array }

type Request = { second: number; hour: number; screen: Screen; audience: number }

type Rule =
  | { kind: 'allOf'; rules: Rule[] }
  | { kind: 'anyOf'; rules: Rule[] }
  | { kind: 'not'; rule: Rule }
  | { kind: 'hasTag'; tag: string }
  /** `to` is exclusive; the span may run past midnight. */
  | { kind: 'hours'; from: number; to: number }
  | { kind: 'portrait' }
  | { kind: 'minAudience'; audience: number }

type Campaign = {
  id: number
  advertiser: number
  category: number
  bidCents: number
  /** Percent added to the bid in peak hours. */
  peakBoost: number
  budget: number
  /** Plays a day. */
  capPerScreen: number
  /** Bit d is set if the campaign runs on weekday d. */
  weekdays: number
  countries: string[]
  venues: string[]
  rule: Rule
}

const REJECTIONS = ['blocked', 'targeting', 'floor', 'budget', 'pacing', 'frequency', 'separation'] as const
type Rejection = (typeof REJECTIONS)[number]

type Bid = { flight: Flight; bidCents: number }
type Play = { hour: number; screen: Screen; campaign: Campaign; audience: number; cost: number }

function matches(rule: Rule, request: Request): boolean {
  switch (rule.kind) {
    case 'allOf':
      return rule.rules.every((part) => matches(part, request))
    case 'anyOf':
      return rule.rules.some((part) => matches(part, request))
    case 'not':
      return !matches(rule.rule, request)
    case 'hasTag':
      return request.screen.tags.includes(rule.tag)
    case 'hours':
      return rule.from < rule.to
        ? request.hour >= rule.from && request.hour < rule.to
        : request.hour >= rule.from || request.hour < rule.to
    case 'portrait':
      return request.screen.height > request.screen.width
    case 'minAudience':
      return request.audience >= rule.audience
  }
}

function isPeak(hour: number): boolean {
  return (hour >= 7 && hour < 9) || (hour >= 16 && hour < 19)
}

function bidAt(campaign: Campaign, hour: number): number {
  return isPeak(hour) ? Math.floor((campaign.bidCents * (100 + campaign.peakBoost)) / 100) : campaign.bidCents
}

/** One campaign's day. */
class Flight {
  readonly campaign: Campaign
  rate = FULL_RATE
  plays = 0
  audience = 0
  spent = 0
  readonly rejections: Record<Rejection, number> = { blocked: 0, targeting: 0, floor: 0, budget: 0, pacing: 0, frequency: 0, separation: 0 }

  constructor(campaign: Campaign) {
    this.campaign = campaign
  }

  canAfford(cost: number): boolean {
    return this.spent + cost <= this.campaign.budget
  }

  record(play: Play): void {
    this.plays++
    this.audience += play.audience
    this.spent += play.cost
  }
}

/** What has played on one screen today. */
class ScreenHistory {
  private readonly playsByCampaign = new Map<number, number>()
  /** Latest first. */
  private readonly recent: Campaign[] = []

  playsOf(campaign: Campaign): number {
    return this.playsByCampaign.get(campaign.id) ?? 0
  }

  isSeparate(campaign: Campaign): boolean {
    return this.recent.every((played, ago) => played.category !== campaign.category || (played.advertiser === campaign.advertiser && ago > 0))
  }

  record(campaign: Campaign): void {
    this.playsByCampaign.set(campaign.id, this.playsOf(campaign) + 1)
    this.recent.unshift(campaign)
    if (this.recent.length > SEPARATION) this.recent.pop()
  }
}

/** Finds the campaigns that target a country and venue, as positions in the campaign list. */
class TargetingIndex {
  private readonly byCountry = new Map<string, Map<string, number[]>>()

  constructor(campaigns: Campaign[], weekday: number) {
    for (const [position, { weekdays, countries, venues }] of campaigns.entries()) {
      if (((weekdays >>> weekday) & 1) === 0) continue
      for (const country of countries) {
        const byVenue = this.byCountry.getOrInsertComputed(country, () => new Map())
        for (const venue of venues) byVenue.getOrInsertComputed(venue, () => []).push(position)
      }
    }
  }

  find(screen: Screen): number[] {
    return this.byCountry.get(screen.country)?.get(screen.venue) ?? []
  }
}

/** Holds back campaigns that spend faster than the day passes. */
class Pacer {
  private readonly rng: Rng
  private nextReview = PACING_INTERVAL

  constructor(seed: number) {
    this.rng = new Rng(seed)
  }

  admits(flight: Flight): boolean {
    return this.rng.below(FULL_RATE) < flight.rate
  }

  review(second: number, flights: Flight[]): void {
    for (; second >= this.nextReview; this.nextReview += PACING_INTERVAL) {
      for (const flight of flights) {
        const isAhead = flight.spent * SECONDS_PER_DAY > flight.campaign.budget * this.nextReview
        flight.rate = isAhead ? Math.max(10, Math.floor((flight.rate * 8) / 10)) : Math.min(FULL_RATE, Math.floor((flight.rate * 11) / 10) + 1)
      }
    }
  }
}

/** The winner and the CPM it pays, or undefined without bids. */
function runAuction(bids: Bid[], floorCents: number): { winner: Flight; priceCents: number } | undefined {
  let best: Bid | undefined
  let runnerUpCents = 0
  for (const bid of bids) {
    // Bids come in id order, so the lower id keeps a tie.
    if (best === undefined || bid.bidCents > best.bidCents) {
      runnerUpCents = best?.bidCents ?? 0
      best = bid
    } else {
      runnerUpCents = Math.max(runnerUpCents, bid.bidCents)
    }
  }
  if (best === undefined) return undefined
  return { winner: best.flight, priceCents: Math.min(best.bidCents, Math.max(floorCents, runnerUpCents + 1)) }
}

class AdServer {
  readonly flights: Flight[]
  private readonly index: TargetingIndex
  private readonly pacer: Pacer
  private readonly histories: ScreenHistory[]

  constructor(campaigns: Campaign[], screens: number, weekday: number, seed: number) {
    this.flights = campaigns.map((campaign) => new Flight(campaign))
    this.index = new TargetingIndex(campaigns, weekday)
    this.pacer = new Pacer(seed)
    this.histories = Array.from({ length: screens }, () => new ScreenHistory())
  }

  /** Sells one slot. Requests must arrive in order of time. */
  serve(request: Request): Play | undefined {
    const { screen, hour, audience } = request
    const history = this.histories[screen.id - 1]!
    this.pacer.review(request.second, this.flights)

    const bids: Bid[] = []
    for (const position of this.index.find(screen)) {
      const flight = this.flights[position]!
      const bidCents = bidAt(flight.campaign, hour)
      const rejection = this.findRejection(flight, bidCents, request, history)
      if (rejection === undefined) bids.push({ flight, bidCents })
      else flight.rejections[rejection]++
    }
    const sale = runAuction(bids, screen.floorCents)
    if (sale === undefined) return undefined

    const { campaign } = sale.winner
    const play: Play = { hour, screen, campaign, audience, cost: sale.priceCents * audience }
    sale.winner.record(play)
    history.record(campaign)
    return play
  }

  private findRejection(flight: Flight, bidCents: number, request: Request, history: ScreenHistory): Rejection | undefined {
    const { campaign } = flight
    const { screen, audience } = request
    if (((screen.blockedCategories >>> campaign.category) & 1) === 1) return 'blocked'
    if (!matches(campaign.rule, request)) return 'targeting'
    if (bidCents < screen.floorCents) return 'floor'
    if (!flight.canAfford(bidCents * audience)) return 'budget'
    if (!this.pacer.admits(flight)) return 'pacing'
    if (history.playsOf(campaign) >= campaign.capPerScreen) return 'frequency'
    if (!history.isSeparate(campaign)) return 'separation'
    return undefined
  }
}

type HourLine = { requests: number; plays: number }
type CountryLine = { country: string; plays: number; audience: number; spent: number }
type AdvertiserLine = { advertiser: number; plays: number; spent: number; screens: Set<number> }
type Report = {
  closed: number
  unsold: number
  hours: HourLine[]
  countries: CountryLine[]
  advertisers: AdvertiserLine[]
  flights: Flight[]
}

function simulateDay(sites: Site[], campaigns: Campaign[], day: number): Report {
  const weekday = day % 7
  const rng = new Rng(day)
  const server = new AdServer(campaigns, sites.length, weekday, day + 1000)
  const hours = Array.from({ length: 24 }, (): HourLine => ({ requests: 0, plays: 0 }))
  const log: Play[] = []
  let closed = 0
  for (let n = 0; n < REQUESTS_PER_DAY; n++) {
    const second = Math.floor((n * SECONDS_PER_DAY) / REQUESTS_PER_DAY)
    const hour = Math.floor(second / 3600)
    const { screen, hourly } = sites[rng.below(sites.length)]!
    if (hour < screen.openHour || hour >= screen.closeHour) {
      closed++
      continue
    }
    hours[hour]!.requests++
    const audience = 1 + Math.floor(hourly[weekday * 24 + hour]! / 60)
    const play = server.serve({ second, hour, screen, audience })
    if (play !== undefined) log.push(play)
  }
  return summarise(log, server.flights, hours, closed)
}

function summarise(log: Play[], flights: Flight[], hours: HourLine[], closed: number): Report {
  const countries = new Map<string, CountryLine>()
  const advertisers = new Map<number, AdvertiserLine>()
  for (const { hour, screen, campaign, audience, cost } of log) {
    hours[hour]!.plays++

    const country = countries.getOrInsertComputed(screen.country, (country) => ({ country, plays: 0, audience: 0, spent: 0 }))
    country.plays++
    country.audience += audience
    country.spent += cost

    const advertiser = advertisers.getOrInsertComputed(campaign.advertiser, (id) => ({ advertiser: id, plays: 0, spent: 0, screens: new Set() }))
    advertiser.plays++
    advertiser.spent += cost
    advertiser.screens.add(screen.id)
  }
  return {
    closed,
    unsold: REQUESTS_PER_DAY - closed - log.length,
    hours,
    countries: [...countries.values()].sort((a, b) => (a.country < b.country ? -1 : 1)),
    advertisers: [...advertisers.values()].sort((a, b) => b.spent - a.spent || a.advertiser - b.advertiser),
    flights: flights.toSorted((a, b) => b.spent - a.spent || a.campaign.id - b.campaign.id),
  }
}

function ratio(part: number, whole: number): number {
  return whole === 0 ? 0 : part / whole
}

function hashReport(hash: Hash, report: Report): void {
  hash.add(report.closed)
  hash.add(report.unsold)
  for (const { requests, plays } of report.hours) {
    hash.add(requests)
    hash.add(plays)
    hash.addFloat(ratio(plays, requests))
  }
  for (const { country, plays, audience, spent } of report.countries) {
    hash.addString(country)
    hash.add(plays)
    hash.add(audience)
    hash.add(spent)
  }
  for (const { advertiser, plays, spent, screens } of report.advertisers) {
    hash.add(advertiser)
    hash.add(plays)
    hash.add(spent)
    hash.add(screens.size)
  }
  for (const { campaign, plays, audience, spent, rejections } of report.flights) {
    hash.add(campaign.id)
    hash.add(plays)
    hash.add(audience)
    hash.add(spent)
    hash.addFloat(ratio(spent, campaign.budget))
    hash.addFloat(ratio(spent, audience))
    for (const reason of REJECTIONS) hash.add(rejections[reason])
  }
}

function drawTag(rng: Rng): Rule {
  return { kind: 'hasTag', tag: TAGS[rng.below(32)]! }
}

function drawRule(rng: Rng): Rule {
  const rules: Rule[] = []
  if (rng.below(2) === 0) {
    const from = rng.below(24)
    rules.push({ kind: 'hours', from, to: (from + 6 + rng.below(12)) % 24 })
  }
  if (rng.below(3) === 0) {
    const count = 4 + rng.below(8)
    rules.push({ kind: 'anyOf', rules: Array.from({ length: count }, () => drawTag(rng)) })
  }
  if (rng.below(3) === 0) rules.push({ kind: 'not', rule: drawTag(rng) })
  if (rng.below(4) === 0) rules.push({ kind: 'portrait' })
  if (rng.below(3) === 0) rules.push({ kind: 'minAudience', audience: rng.below(12) })
  return { kind: 'allOf', rules }
}

function drawCampaign(rng: Rng, id: number): Campaign {
  const advertiser = 1 + rng.below(120)
  return {
    id,
    advertiser,
    category: advertiser % 24,
    bidCents: 200 + rng.below(2300),
    peakBoost: rng.below(50),
    budget: (20 + rng.below(200)) * 50_000,
    capPerScreen: 1 + rng.below(6),
    weekdays: 1 + rng.below(127),
    countries: COUNTRIES.filter(() => rng.below(4) === 0),
    venues: VENUES.filter(() => rng.below(3) === 0),
    rule: drawRule(rng),
  }
}

const sites = makePool(2_000, 5).map((screen): Site => ({ screen, hourly: hourlyImpressions(screen) }))
const campaignRng = new Rng(5)
const campaigns = Array.from({ length: 500 }, (_, i) => drawCampaign(campaignRng, i + 1))

run((i) => {
  const hash = new Hash()
  hashReport(hash, simulateDay(sites, campaigns, i))
  return hash.value
})
