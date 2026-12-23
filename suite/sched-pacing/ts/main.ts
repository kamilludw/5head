import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CATEGORY_COUNT, COUNTRIES, type Screen, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const FLIGHT_DAYS = 28
const CAMPAIGNS = 120
const GAIN = 2
const MAX_CORRECTION = 0.2
const MIN_RATE = 0.25
const MAX_RATE = 4

/** What a screen is expected to deliver, by hour of the week and by day of the week. */
type Forecast = { hours: Int32Array; days: number[] }

type Campaign = {
  countries: string[]
  category: number
  firstDay: number
  lastDay: number
  goal: number
  served: number
  /** The fields below are set by the daily replan. */
  aim: number
  servedToday: number
  /** Forecast for today of the screens it can use. */
  reachable: number
  rate: number
}

/** What a campaign wants from one screen today. */
type Line = { campaign: Campaign; quota: number; asked: number }

/** Other buyers take `taken` of a country's impressions before hour `until`. */
type Spike = { until: number; taken: number }

function forecastOf(screen: Screen): Forecast {
  const hours = hourlyImpressions(screen)
  const days = Array.from({ length: 7 }, (_, day) => hours.subarray(day * 24, day * 24 + 24).reduce((a, b) => a + b, 0))
  return { hours, days }
}

function mayRun(campaign: Campaign, screen: Screen): boolean {
  return campaign.countries.includes(screen.country) && ((screen.blockedCategories >>> campaign.category) & 1) === 0
}

function isInFlight(campaign: Campaign, day: number): boolean {
  return campaign.firstDay <= day && day <= campaign.lastDay
}

function clamp(x: number, low: number, high: number): number {
  return Math.min(Math.max(x, low), high)
}

const pool = makePool(650, 4)
const forecasts = pool.map(forecastOf)
const networkForecast = Array.from({ length: 168 }, (_, hour) => forecasts.reduce((sum, f) => sum + f.hours[hour]!, 0))

function drawCampaign(rng: Rng): Campaign {
  const countries = Array.from({ length: 3 }, () => COUNTRIES[rng.below(12)]!)
  const category = rng.below(CATEGORY_COUNT)
  const firstDay = rng.below(FLIGHT_DAYS - 6)
  const lastDay = firstDay + 6 + rng.below(FLIGHT_DAYS - 6 - firstDay)
  const percent = 1 + rng.below(8)
  const campaign = { countries, category, firstDay, lastDay, goal: 0, served: 0, aim: 0, servedToday: 0, reachable: 0, rate: 1 }
  let supply = 0
  for (const [s, screen] of pool.entries()) {
    if (!mayRun(campaign, screen)) continue
    for (let day = firstDay; day <= lastDay; day++) supply += forecasts[s]!.days[day % 7]!
  }
  campaign.goal = Math.floor((supply * percent) / 100)
  return campaign
}

class Network {
  readonly campaigns: Campaign[]
  /** Campaigns that may run on each screen. */
  private readonly eligible: Campaign[][]
  private lines: Line[][] = []
  /** First hour at which each screen is up again. */
  private readonly downUntil = new Array<number>(pool.length).fill(0)
  private readonly spikes = new Map<string, Spike>()

  constructor(campaigns: Campaign[]) {
    this.campaigns = campaigns
    this.eligible = pool.map((screen) => campaigns.filter((campaign) => mayRun(campaign, screen)))
  }

  disturb(rng: Rng, hour: number): void {
    if (rng.below(2) === 0) {
      const screen = rng.below(pool.length)
      this.downUntil[screen] = hour + 4 + rng.below(60)
    }
    if (rng.below(24) === 0) {
      const country = COUNTRIES[rng.below(12)]!
      const until = hour + 3 + rng.below(10)
      this.spikes.set(country, { until, taken: 0.4 + rng.float() * 0.5 })
    }
  }

  replan(day: number): void {
    const weekday = day % 7
    for (const c of this.campaigns) {
      if (!isInFlight(c, day)) continue
      c.aim = Math.max(c.goal - c.served, 0) / (c.lastDay - day + 1)
      c.servedToday = 0
      c.reachable = 0
      c.rate = 1
    }
    this.lines = this.eligible.map((campaigns, s) => {
      const lines: Line[] = []
      if (this.downUntil[s]! > day * 24) return lines
      for (const campaign of campaigns) {
        if (campaign.aim === 0 || !isInFlight(campaign, day)) continue
        lines.push({ campaign, quota: 0, asked: 0 })
        campaign.reachable += forecasts[s]!.days[weekday]!
      }
      return lines
    })
    for (const [s, lines] of this.lines.entries()) {
      for (const line of lines) {
        line.quota = (line.campaign.aim * forecasts[s]!.days[weekday]!) / line.campaign.reachable
      }
    }
  }

  serve(hour: number): void {
    for (const [s, lines] of this.lines.entries()) {
      const { hours, days } = forecasts[s]!
      const expected = hours[hour % 168]!
      if (expected === 0 || lines.length === 0 || this.downUntil[s]! > hour) continue
      const spike = this.spikes.get(pool[s]!.country)
      const supply = spike !== undefined && spike.until > hour ? Math.floor(expected * (1 - spike.taken)) : expected
      const shareOfDay = expected / days[Math.floor(hour / 24) % 7]!
      let asked = 0
      for (const line of lines) {
        line.asked = line.quota * shareOfDay * line.campaign.rate
        asked += line.asked
      }
      const scale = asked > supply ? supply / asked : 1
      for (const { campaign, asked } of lines) campaign.servedToday += Math.floor(asked * scale)
    }
  }

  steer(day: number, shareOfDay: number): void {
    for (const c of this.campaigns) {
      if (c.aim === 0 || !isInFlight(c, day)) continue
      const behind = (c.aim * shareOfDay - c.servedToday) / c.aim
      const correction = clamp(GAIN * behind, -MAX_CORRECTION, MAX_CORRECTION)
      c.rate = clamp(c.rate * (1 + correction), MIN_RATE, MAX_RATE)
    }
  }
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  const network = new Network(Array.from({ length: CAMPAIGNS }, () => drawCampaign(rng)))
  for (let day = 0; day < FLIGHT_DAYS; day++) {
    network.replan(day)
    const today = networkForecast.slice((day % 7) * 24, (day % 7) * 24 + 24)
    const wholeDay = today.reduce((a, b) => a + b, 0)
    let soFar = 0
    for (const [hourOfDay, expected] of today.entries()) {
      const hour = day * 24 + hourOfDay
      network.disturb(rng, hour)
      network.serve(hour)
      soFar += expected
      network.steer(day, soFar / wholeDay)
    }
    for (const c of network.campaigns) {
      if (!isInFlight(c, day)) continue
      c.served += c.servedToday
      hash.add(c.served)
      hash.addFloat(c.rate)
    }
  }
  for (const c of network.campaigns) {
    hash.add(c.goal)
    hash.add(Math.max(c.goal - c.served, 0))
  }
  return hash.value
})
