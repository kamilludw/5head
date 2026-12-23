import { parentPort, workerData } from 'node:worker_threads'
import { forecastScreen } from './forecast.ts'
import { FORECAST_DAYS, HISTORY_DAYS, type Job, type Share, WINDOW_DAYS } from './grid.ts'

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
