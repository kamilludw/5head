import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos } from '../../lib/ts/math.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

const TOURS = 8
const STOPS = 250
const MIN_SCREENS = 300
const MOVE_LIMIT = 120
const LONGEST_RUN = 3

const METRES_PER_DEGREE = 111_320
const RADIAN = 0.017453292519943295

/** A screen and its place in metres from the first screen of its city. */
type Stop = { id: number; x: number; y: number }

function toStops(screens: Screen[]): Stop[] {
  const { lat: lat0, lon: lon0 } = screens[0]!
  const cosLat = cos(lat0 * RADIAN)
  return screens.map(({ id, lat, lon }) => ({
    id,
    x: Math.floor((lon - lon0) * METRES_PER_DEGREE * cosLat + 0.5),
    y: Math.floor((lat - lat0) * METRES_PER_DEGREE + 0.5),
  }))
}

function makeCities(): Stop[][] {
  const byCity = new Map<string, Screen[]>()
  for (const screen of makePool(20_000, 3)) {
    const screens = byCity.get(screen.city)
    if (screens === undefined) byCity.set(screen.city, [screen])
    else screens.push(screen)
  }
  return [...byCity.values()].filter((screens) => screens.length >= MIN_SCREENS).map(toStops)
}

function drawStops(rng: Rng, city: Stop[]): Stop[] {
  const stops = [...city]
  for (let n = 0; n < STOPS; n++) {
    const other = n + rng.below(stops.length - n)
    const stop = stops[n]!
    stops[n] = stops[other]!
    stops[other] = stop
  }
  return stops.slice(0, STOPS)
}

class Distances {
  readonly size: number
  private readonly metres: Int32Array

  constructor(stops: Stop[]) {
    this.size = stops.length
    this.metres = new Int32Array(stops.length * stops.length)
    for (const [a, from] of stops.entries()) {
      for (const [b, to] of stops.entries()) {
        const dx = from.x - to.x
        const dy = from.y - to.y
        this.metres[a * this.size + b] = Math.floor(Math.sqrt(dx * dx + dy * dy) + 0.5)
      }
    }
  }

  between(a: number, b: number): number {
    return this.metres[a * this.size + b]!
  }
}

function nearestNeighbour(distances: Distances): Int32Array {
  const { size } = distances
  const order = new Int32Array(size)
  const isVisited = new Uint8Array(size)
  isVisited[0] = 1
  for (let n = 1; n < size; n++) {
    let nearest = -1
    let least = Infinity
    for (let stop = 0; stop < size; stop++) {
      if (isVisited[stop] === 1) continue
      const metres = distances.between(order[n - 1]!, stop)
      if (metres < least) {
        nearest = stop
        least = metres
      }
    }
    order[n] = nearest
    isVisited[nearest] = 1
  }
  return order
}

/** A closed tour, improved step by step. */
class Tour {
  /** The first stop never moves. */
  readonly order: Int32Array
  twoOptMoves = 0
  orOptMoves = 0
  private readonly distances: Distances

  constructor(distances: Distances) {
    this.distances = distances
    this.order = nearestNeighbour(distances)
  }

  length(): number {
    let metres = 0
    for (let i = 0; i < this.order.length; i++) metres += this.distances.between(this.at(i), this.at(i + 1))
    return metres
  }

  improve(): void {
    let before: number
    do {
      before = this.moves
      this.twoOpt()
      this.orOpt()
    } while (this.moves > before && this.moves < MOVE_LIMIT)
  }

  private get moves(): number {
    return this.twoOptMoves + this.orOptMoves
  }

  /** The stop at a position; the last is followed by the first. */
  private at(position: number): number {
    return this.order[position === this.order.length ? 0 : position]!
  }

  private reverse(from: number, end: number): void {
    this.order.subarray(from, end).reverse()
  }

  private twoOpt(): void {
    const { distances, order } = this
    for (let i = 0; i < order.length; i++) {
      for (let j = i + 2; j < order.length; j++) {
        if (this.moves === MOVE_LIMIT) return
        const a = this.at(i)
        const b = this.at(i + 1)
        const c = this.at(j)
        const d = this.at(j + 1)
        const now = distances.between(a, b) + distances.between(c, d)
        if (distances.between(a, c) + distances.between(b, d) >= now) continue
        this.reverse(i + 1, j + 1)
        this.twoOptMoves++
      }
    }
  }

  private orOpt(): void {
    for (let length = 1; length <= LONGEST_RUN; length++) {
      for (let start = 1; start + length <= this.order.length; start++) {
        if (this.moves === MOVE_LIMIT) return
        if (this.moveRun(start, length)) this.orOptMoves++
      }
    }
  }

  /** Moves the run to where it adds least to the tour, if that is a gain. */
  private moveRun(start: number, length: number): boolean {
    const { distances, order } = this
    const end = start + length
    const before = this.at(start - 1)
    const first = this.at(start)
    const last = this.at(end - 1)
    const after = this.at(end)
    const saved = distances.between(before, first) + distances.between(last, after) - distances.between(before, after)

    let least = saved
    let target = -1
    let isTurned = false
    for (let i = 0; i < order.length; i++) {
      if (i >= start - 1 && i < end) continue
      const from = this.at(i)
      const to = this.at(i + 1)
      const leg = distances.between(from, to)
      const added = distances.between(from, first) + distances.between(last, to) - leg
      if (added < least) {
        least = added
        target = i
        isTurned = false
      }
      const addedTurned = distances.between(from, last) + distances.between(first, to) - leg
      if (addedTurned < least) {
        least = addedTurned
        target = i
        isTurned = true
      }
    }
    if (target === -1) return false

    // Turning the run and what it passes over swaps the two, but leaves both backwards.
    if (target < start) {
      const landing = target + 1
      this.reverse(landing, end)
      this.reverse(landing + length, end)
      if (!isTurned) this.reverse(landing, landing + length)
    } else {
      const landing = target + 1 - length
      this.reverse(start, target + 1)
      this.reverse(start, landing)
      if (!isTurned) this.reverse(landing, target + 1)
    }
    return true
  }
}

const cities = makeCities()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < TOURS; n++) {
    const stops = drawStops(rng, cities[rng.below(cities.length)]!)
    const tour = new Tour(new Distances(stops))
    hash.add(tour.length())
    tour.improve()
    hash.add(tour.twoOptMoves)
    hash.add(tour.orOptMoves)
    hash.add(tour.length())
    for (const stop of tour.order) hash.add(stops[stop]!.id)
  }
  return hash.value
})
