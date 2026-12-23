import { parentPort, workerData } from 'node:worker_threads'
import { FORECAST_DAYS, HISTORY_DAYS, type Job, type Share, WINDOW_DAYS } from './grid.ts'

const TREND_SMOOTHING = 0.02
const SMOOTHING_PAIRS = [
  { alpha: 0.1, gamma: 0.1 },
  { alpha: 0.1, gamma: 0.3 },
  { alpha: 0.3, gamma: 0.1 },
  { alpha: 0.3, gamma: 0.3 },
  { alpha: 0.5, gamma: 0.1 },
  { alpha: 0.5, gamma: 0.3 },
]

type Smoothing = { alpha: number; gamma: number }
type Model = { level: number; trend: number; season: number[]; days: number }

function mean(values: Int32Array): number {
  let sum = 0
  for (const value of values) sum += value
  return sum / values.length
}

function fit(values: Int32Array, { alpha, gamma }: Smoothing): Model {
  let level = mean(values.subarray(0, 7))
  let trend = (mean(values.subarray(7, 14)) - level) / 7
  const season = Array.from(values.subarray(0, 7), (value) => value - level)
  for (let day = 7; day < values.length; day++) {
    const value = values[day]!
    const seasonal = season[day % 7]!
    const before = level
    level = alpha * (value - seasonal) + (1 - alpha) * (before + trend)
    trend = TREND_SMOOTHING * (level - before) + (1 - TREND_SMOOTHING) * trend
    season[day % 7] = gamma * (value - level) + (1 - gamma) * seasonal
  }
  return { level, trend, season, days: values.length }
}

/** `ahead` is 0 for the first day after the ones the model was fitted to. */
function predict(model: Model, ahead: number): number {
  return model.level + (ahead + 1) * model.trend + model.season[(model.days + ahead) % 7]!
}

function testError(window: Int32Array, smoothing: Smoothing): number {
  const model = fit(window.subarray(0, WINDOW_DAYS - FORECAST_DAYS), smoothing)
  let error = 0
  for (let ahead = 0; ahead < FORECAST_DAYS; ahead++) {
    error += Math.abs(window[model.days + ahead]! - predict(model, ahead))
  }
  return error
}

/** Fills `forecast` and returns the index of the smoothing pair it used. */
function forecastScreen(window: Int32Array, forecast: Int32Array): number {
  let winner = 0
  let lowest = Infinity
  for (const [i, smoothing] of SMOOTHING_PAIRS.entries()) {
    const error = testError(window, smoothing)
    if (error < lowest) {
      winner = i
      lowest = error
    }
  }
  const model = fit(window, SMOOTHING_PAIRS[winner]!)
  for (let ahead = 0; ahead < FORECAST_DAYS; ahead++) {
    forecast[ahead] = Math.max(0, Math.floor(predict(model, ahead) + 0.5))
  }
  return winner
}

const { history, forecasts, winners, firstScreen, endScreen } = workerData as Share
const port = parentPort!

port.on('message', (job: Job) => {
  for (let s = firstScreen; s < endScreen; s++) {
    const start = s * HISTORY_DAYS + job.startDay
    const forecast = forecasts.subarray(s * FORECAST_DAYS, (s + 1) * FORECAST_DAYS)
    winners[s] = forecastScreen(history.subarray(start, start + WINDOW_DAYS), forecast)
  }
  port.postMessage(job)
})
