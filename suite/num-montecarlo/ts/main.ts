import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { exp } from '../../lib/ts/math.ts'

const CAMPAIGNS = 16
const PATHS = 1000
const WEEKDAYS = [0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8]
const PERCENTILES = [10, 50, 90]

type Campaign = {
  days: number
  /** Ad breaks on offer on an average day. */
  breaks: number
  winRate: number
  outageRate: number
  goal: number
  dailyCap: number
}

type Path = {
  /** Plays delivered by the end of each week. */
  weekly: number[]
  /** The day on which the goal was reached, from 1. */
  finishedOn: number | undefined
}

type Forecast = {
  weeklyPercentiles: number[][]
  onGoal: number
  finishingDays: number
  mean: number
  deviation: number
}

function drawCampaign(rng: Rng): Campaign {
  const days = 7 * (1 + rng.below(4))
  const breaks = 6 + rng.float() * 20
  const winRate = 0.2 + rng.float() * 0.4
  const outageRate = rng.float() * 0.05
  const ambition = 0.8 + rng.float() * 0.3
  const goal = Math.floor(days * breaks * winRate * ambition)
  return { days, breaks, winRate, outageRate, goal, dailyCap: Math.ceil((goal * 1.5) / days) }
}

function poisson(rng: Rng, mean: number): number {
  const limit = exp(-mean)
  let product = rng.float()
  let count = 0
  while (product > limit) {
    product *= rng.float()
    count++
  }
  return count
}

function power(base: number, exponent: number): number {
  let result = 1
  let square = base
  for (let n = exponent; n > 0; n >>= 1) {
    if (n % 2 === 1) result *= square
    square *= square
  }
  return result
}

/** The number of successes in `n` trials, by inversion. */
function binomial(rng: Rng, n: number, p: number): number {
  const odds = p / (1 - p)
  let chance = power(1 - p, n)
  let u = rng.float()
  let successes = 0
  while (u > chance && successes < n) {
    u -= chance
    successes++
    chance *= ((n + 1) * odds) / successes - odds
  }
  return successes
}

function simulate(rng: Rng, campaign: Campaign): Path {
  const { days, breaks, winRate, outageRate, goal, dailyCap } = campaign
  const demand = 0.75 + rng.float() * 0.5
  const weekly: number[] = []
  let finishedOn: number | undefined
  let delivered = 0
  for (let day = 0; day < days; day++) {
    if (delivered < goal) {
      const outage = rng.float() < outageRate
      const mean = breaks * WEEKDAYS[day % 7]! * demand
      const offered = poisson(rng, outage ? mean * 0.25 : mean)
      const isBehind = delivered * days < goal * day
      const won = binomial(rng, offered, isBehind ? Math.min(0.95, winRate * 1.3) : winRate)
      delivered += Math.min(won, dailyCap, goal - delivered)
      if (delivered === goal) finishedOn = day + 1
    }
    if (day % 7 === 6) weekly.push(delivered)
  }
  return { weekly, finishedOn }
}

function forecast(rng: Rng, campaign: Campaign): Forecast {
  const paths = Array.from({ length: PATHS }, () => simulate(rng, campaign))
  const weeklyPercentiles: number[][] = []
  for (let week = 0; week < campaign.days / 7; week++) {
    const sorted = paths.map((path) => path.weekly[week]!).sort((a, b) => a - b)
    weeklyPercentiles.push(PERCENTILES.map((percentile) => sorted[(PATHS * percentile) / 100 - 1]!))
  }
  let onGoal = 0
  let finishingDays = 0
  let plays = 0
  for (const { weekly, finishedOn } of paths) {
    plays += weekly.at(-1)!
    if (finishedOn === undefined) continue
    onGoal++
    finishingDays += finishedOn
  }
  const mean = plays / PATHS
  let squares = 0
  for (const { weekly } of paths) {
    const deviation = weekly.at(-1)! - mean
    squares += deviation * deviation
  }
  return { weeklyPercentiles, onGoal, finishingDays, mean, deviation: Math.sqrt(squares / PATHS) }
}

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < CAMPAIGNS; n++) {
    const campaign = drawCampaign(rng)
    const { weeklyPercentiles, onGoal, finishingDays, mean, deviation } = forecast(rng, campaign)
    hash.add(campaign.goal)
    for (const plays of weeklyPercentiles.flat()) hash.add(plays)
    hash.add(onGoal)
    hash.add(finishingDays)
    hash.addFloat(mean)
    hash.addFloat(deviation)
  }
  return hash.value
})
