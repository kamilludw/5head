import { nextMessage } from '../../lib/bun/worker.ts'
import { forecastScreen } from '../ts/forecast.ts'
import { FORECAST_DAYS, HISTORY_DAYS, type Job, type Share, WINDOW_DAYS } from '../ts/grid.ts'

declare const self: Worker

const { history, forecasts, winners, firstScreen, endScreen } = await nextMessage<Share>(self)

self.onmessage = ({ data: job }: MessageEvent<Job>) => {
  for (let s = firstScreen; s < endScreen; s++) {
    const start = s * HISTORY_DAYS + job.startDay
    const forecast = forecasts.subarray(s * FORECAST_DAYS, (s + 1) * FORECAST_DAYS)
    winners[s] = forecastScreen(history.subarray(start, start + WINDOW_DAYS), forecast)
  }
  self.postMessage(job)
}
self.postMessage('ready')
