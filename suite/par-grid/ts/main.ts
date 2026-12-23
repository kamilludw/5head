import { once } from 'node:events'
import { Worker } from 'node:worker_threads'
import { Hash, Rng, printResult } from '../../lib/ts/bench.ts'
import { HEIGHT, type Job, type Plate, STEPS, type Share, THREADS, WIDTH } from './grid.ts'

const PLATES = 64
const LARGEST_PLATE = 80
const SAMPLE_EVERY = 101

function sharedDoubles(length: number): Float64Array {
  return new Float64Array(new SharedArrayBuffer(length * Float64Array.BYTES_PER_ELEMENT))
}

function drawPlate(rng: Rng): Plate {
  const left = rng.below(WIDTH - LARGEST_PLATE)
  const top = rng.below(HEIGHT - LARGEST_PLATE)
  const width = 20 + rng.below(60)
  const height = 20 + rng.below(60)
  return { left, top, width, height, temperature: 40 + 50 * rng.float() }
}

const conductivity = sharedDoubles(WIDTH * HEIGHT)
const setup = new Rng(1)
for (let cell = 0; cell < conductivity.length; cell++) conductivity[cell] = 0.05 + 0.2 * setup.float()

const grids: Share['grids'] = [sharedDoubles(WIDTH * HEIGHT), sharedDoubles(WIDTH * HEIGHT)]
const rowSums = sharedDoubles(HEIGHT)
const barrier = new Int32Array(new SharedArrayBuffer(2 * Int32Array.BYTES_PER_ELEMENT))
const workers = Array.from({ length: THREADS }, (_, t) => {
  const firstRow = (t * HEIGHT) / THREADS
  const endRow = ((t + 1) * HEIGHT) / THREADS
  const share: Share = { grids, conductivity, rowSums, barrier, firstRow, endRow }
  // The build turns worker.ts into worker.js.
  return new Worker(new URL('./worker.js', import.meta.url), { workerData: share })
})
await Promise.all(workers.map((worker) => once(worker, 'online')))

async function iterate(i: number): Promise<number> {
  const rng = new Rng(i)
  const job: Job = { plates: Array.from({ length: PLATES }, () => drawPlate(rng)) }
  const answers = workers.map((worker) => once(worker, 'message'))
  for (const worker of workers) worker.postMessage(job)
  await Promise.all(answers)

  const hash = new Hash()
  for (const sum of rowSums) hash.addFloat(sum)
  const final = grids[STEPS % 2]!
  for (let cell = 0; cell < final.length; cell += SAMPLE_EVERY) hash.addFloat(final[cell]!)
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
