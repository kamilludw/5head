import { once } from 'node:events'
import { Worker } from 'node:worker_threads'
import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'
import { FORECAST_DAYS, HISTORY_DAYS, type Job, SCREENS, type Share, WINDOW_DAYS } from './grid.ts'

const THREADS = 4
const WEEKDAYS = [95, 100, 100, 105, 120, 110, 70]

function sharedInts(length: number): Int32Array {
  return new Int32Array(new SharedArrayBuffer(length * Int32Array.BYTES_PER_ELEMENT))
}

function fillHistory(pool: Screen[], history: Int32Array): void {
  for (const [s, screen] of pool.entries()) {
    const rng = new Rng(screen.id)
    const growth = rng.below(5) - 2
    for (let day = 0; day < HISTORY_DAYS; day++) {
      const noise = 80 + rng.below(41)
      const scaled = screen.weeklyImpressions * WEEKDAYS[day % 7]! * (1000 + growth * day) * noise
      history[s * HISTORY_DAYS + day] = Math.floor(scaled / 70_000_000)
    }
  }
}

const history = sharedInts(SCREENS * HISTORY_DAYS)
const forecasts = sharedInts(SCREENS * FORECAST_DAYS)
const winners = sharedInts(SCREENS)
fillHistory(makePool(SCREENS, 1), history)

const workers = Array.from({ length: THREADS }, (_, t) => {
  const firstScreen = (t * SCREENS) / THREADS
  const endScreen = ((t + 1) * SCREENS) / THREADS
  const share: Share = { history, forecasts, winners, firstScreen, endScreen }
  // The build turns worker.ts into worker.js.
  return new Worker(new URL('./worker.js', import.meta.url), { workerData: share })
})
await Promise.all(workers.map((worker) => once(worker, 'online')))

async function iterate(i: number): Promise<number> {
  const job: Job = { startDay: i % (HISTORY_DAYS - WINDOW_DAYS) }
  const answers = workers.map((worker) => once(worker, 'message'))
  for (const worker of workers) worker.postMessage(job)
  await Promise.all(answers)

  const hash = new Hash()
  for (const forecast of forecasts) hash.add(forecast)
  for (const winner of winners) hash.add(winner)
  return hash.value
}

const rounds = Number(process.argv[2] ?? 10)
const iterationsMs: number[] = []
const checksum = new Hash()
for (let i = 0; i < rounds; i++) {
  const start = performance.now()
  const result = await iterate(i)
  iterationsMs.push(performance.now() - start)
  checksum.add(result)
}
await Promise.all(workers.map((worker) => worker.terminate()))
printResult(checksum.value, iterationsMs)
