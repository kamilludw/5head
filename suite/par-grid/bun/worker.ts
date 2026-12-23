import { nextMessage } from '../../lib/bun/worker.ts'
import { DONE, HEIGHT, type Job, type Plate, STEPS, type Share, THREADS, WIDTH } from '../ts/grid.ts'

declare const self: Worker

const AMBIENT = 20

/** Holds every thread that comes to it until all of them have come. */
class Barrier {
  private static readonly WAITING = 0
  private static readonly ROUND = 1
  private readonly state: Int32Array

  constructor(state: Int32Array) {
    this.state = state
  }

  wait(): void {
    const { WAITING, ROUND } = Barrier
    const round = Atomics.load(this.state, ROUND)
    if (Atomics.add(this.state, WAITING, 1) === THREADS - 1) {
      Atomics.store(this.state, WAITING, 0)
      Atomics.add(this.state, ROUND, 1)
      Atomics.notify(this.state, ROUND)
      return
    }
    while (Atomics.load(this.state, ROUND) === round) Atomics.wait(this.state, ROUND, round)
  }
}

const { grids, conductivity, rowSums, barrier: barrierState, firstRow, endRow } = await nextMessage<Share>(self)
const barrier = new Barrier(barrierState)

function start(grid: Float64Array, plates: Plate[]): void {
  grid.fill(AMBIENT, firstRow * WIDTH, endRow * WIDTH)
  for (const { left, top, width, height, temperature } of plates) {
    for (let y = Math.max(top, firstRow); y < Math.min(top + height, endRow); y++) {
      grid.fill(temperature, y * WIDTH + left, y * WIDTH + left + width)
    }
  }
}

function step(from: Float64Array, to: Float64Array): void {
  for (let y = firstRow; y < endRow; y++) {
    const first = y * WIDTH
    const last = first + WIDTH - 1
    if (y === 0 || y === HEIGHT - 1) {
      to.set(from.subarray(first, last + 1), first)
      continue
    }
    to[first] = from[first]!
    to[last] = from[last]!
    for (let cell = first + 1; cell < last; cell++) {
      const heat = from[cell]!
      const neighbours = from[cell - WIDTH]! + from[cell + WIDTH]! + from[cell - 1]! + from[cell + 1]!
      to[cell] = heat + conductivity[cell]! * (neighbours - 4 * heat)
    }
  }
}

function sumRows(grid: Float64Array): void {
  for (let y = firstRow; y < endRow; y++) {
    let sum = 0
    for (let cell = y * WIDTH; cell < (y + 1) * WIDTH; cell++) sum += grid[cell]!
    rowSums[y] = sum
  }
}

self.onmessage = ({ data: { plates } }: MessageEvent<Job>) => {
  let [from, to] = grids
  start(from, plates)
  barrier.wait()
  for (let n = 0; n < STEPS; n++) {
    step(from, to)
    barrier.wait()
    ;[from, to] = [to, from]
  }
  sumRows(from)
  self.postMessage(DONE)
}
self.postMessage('ready')
