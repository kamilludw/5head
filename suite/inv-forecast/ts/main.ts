import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos, ln } from '../../lib/ts/math.ts'
import { type Screen, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const SCREENS = 3000
const PER_ITERATION = 300
const WEEK = 168
const HISTORY = 6 * WEEK
const TRAINING = 5 * WEEK

type Smoothing = { alpha: number; beta: number; gamma: number }
type Model = { level: number; trend: number; season: Float64Array }
type Forecast = { chosen: number; error: number; hours: Float64Array }

const CANDIDATES: Smoothing[] = [0.05, 0.2, 0.5].flatMap((alpha) =>
  [0, 0.01].flatMap((beta) => [0.1, 0.4].map((gamma) => ({ alpha, beta, gamma }))),
)

function mean(values: Float64Array): number {
  let sum = 0
  for (const value of values) sum += value
  return sum / values.length
}

function fit(history: Float64Array, { alpha, beta, gamma }: Smoothing): Model {
  const middle = (WEEK - 1) / 2
  const firstMean = mean(history.subarray(0, WEEK))
  let trend = (mean(history.subarray(WEEK, 2 * WEEK)) - firstMean) / WEEK
  let level = firstMean + trend * middle
  const season = new Float64Array(WEEK)
  for (let hour = 0; hour < WEEK; hour++) season[hour] = history[hour]! - (firstMean + trend * (hour - middle))

  for (let t = WEEK; t < history.length; t++) {
    const hour = t % WEEK
    const actual = history[t]!
    const previous = level
    level = alpha * (actual - season[hour]!) + (1 - alpha) * (previous + trend)
    trend = beta * (level - previous) + (1 - beta) * trend
    season[hour] = gamma * (actual - level) + (1 - gamma) * season[hour]!
  }
  return { level, trend, season }
}

function nextWeek({ level, trend, season }: Model): Float64Array {
  return season.map((seasonal, hour) => Math.max(level + (hour + 1) * trend + seasonal, 0))
}

function meanAbsoluteError(forecast: Float64Array, actual: Float64Array): number {
  let sum = 0
  for (let i = 0; i < forecast.length; i++) sum += Math.abs(forecast[i]! - actual[i]!)
  return sum / forecast.length
}

function forecast(history: Float64Array): Forecast {
  const training = history.subarray(0, TRAINING)
  const holdout = history.subarray(TRAINING)
  let chosen = 0
  let error = Infinity
  for (const [i, candidate] of CANDIDATES.entries()) {
    const candidateError = meanAbsoluteError(nextWeek(fit(training, candidate)), holdout)
    if (candidateError < error) {
      chosen = i
      error = candidateError
    }
  }
  return { chosen, error, hours: nextWeek(fit(history, CANDIDATES[chosen]!)) }
}

function drawNormal(rng: Rng): number {
  const radius = Math.sqrt(-2 * ln(1 - rng.float()))
  return radius * cos(6.283185307179586 * rng.float())
}

function drawHistory(screen: Screen): Float64Array {
  const rng = new Rng(10_000 + screen.id)
  const growth = (rng.float() - 0.3) * 0.05
  const noise = 0.05 + rng.float() * 0.25
  const hourly = hourlyImpressions(screen)
  const history = new Float64Array(HISTORY)
  for (let t = 0; t < HISTORY; t++) {
    const usual = hourly[t % WEEK]!
    if (usual === 0) continue
    const impressions = usual * (1 + (growth * t) / WEEK) * (1 + noise * drawNormal(rng))
    history[t] = Math.max(Math.floor(impressions + 0.5), 0)
  }
  if (rng.below(4) === 0) {
    const hours = 1 + rng.below(24)
    const start = rng.below(HISTORY)
    history.fill(0, start, start + hours)
  }
  return history
}

const histories = new Float64Array(SCREENS * HISTORY)
for (const [i, screen] of makePool(SCREENS, 6).entries()) histories.set(drawHistory(screen), i * HISTORY)

run((i) => {
  const hash = new Hash()
  const first = new Rng(i).below(SCREENS)
  for (let n = 0; n < PER_ITERATION; n++) {
    const screen = (first + n * 7) % SCREENS
    const { chosen, error, hours } = forecast(histories.subarray(screen * HISTORY, (screen + 1) * HISTORY))
    hash.add(chosen)
    hash.addFloat(error)
    for (const impressions of hours) hash.addFloat(impressions)
  }
  return hash.value
})
