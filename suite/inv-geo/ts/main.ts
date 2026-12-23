import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos, sin } from '../../lib/ts/math.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

const POOL_SIZE = 100_000
const SEARCHES = 4000

const MIN_LAT = 36
const MIN_LON = -10
const CELL_DEGREES = 0.05
const ROWS = 600
const COLUMNS = 800

const EARTH_KM = 6371.0088
const RADIAN = 0.017453292519943295

type Vector = { x: number; y: number; z: number }
type Point = Vector & { id: number; lat: number; lon: number; floorCents: number; impressions: number }
type Centre = Vector & { row: number; column: number; cosLat: number }
type Hit = { point: Point; distance: number }

function toVector(lat: number, lon: number): Vector {
  const cosLat = cos(lat * RADIAN)
  return { x: cosLat * cos(lon * RADIAN), y: cosLat * sin(lon * RADIAN), z: sin(lat * RADIAN) }
}

function toPoint({ id, lat, lon, floorCents, weeklyImpressions }: Screen): Point {
  return { ...toVector(lat, lon), id, lat, lon, floorCents, impressions: weeklyImpressions }
}

function rowOf(lat: number): number {
  return Math.floor((lat - MIN_LAT) / CELL_DEGREES)
}

function columnOf(lon: number): number {
  return Math.floor((lon - MIN_LON) / CELL_DEGREES)
}

function toCentre(lat: number, lon: number): Centre {
  return { ...toVector(lat, lon), row: rowOf(lat), column: columnOf(lon), cosLat: cos(lat * RADIAN) }
}

/** The squared chord; all distances here are, until they are shown. */
function distanceBetween(a: Vector, b: Vector): number {
  const dx = a.x - b.x
  const dy = a.y - b.y
  const dz = a.z - b.z
  return dx * dx + dy * dy + dz * dz
}

function fromKm(km: number): number {
  const chord = 2 * sin(km / (2 * EARTH_KM))
  return chord * chord
}

function toKm(distance: number): number {
  const half = Math.sqrt(distance) / 2
  const square = half * half
  return 2 * EARTH_KM * half * (1 + square * (1 / 6 + square * (3 / 40)))
}

/** The least distance of any point in this ring or a later one. */
function ringDistance(centre: Centre, ring: number): number {
  if (ring < 2) return 0
  const chord = centre.cosLat * sin((ring - 1) * CELL_DEGREES * RADIAN)
  return chord * chord
}

class Grid {
  /** Cell c holds points[starts[c]] up to points[starts[c + 1]]. */
  private readonly starts = new Int32Array(ROWS * COLUMNS + 1)
  private readonly points: Point[]

  constructor(points: Point[]) {
    const { starts } = this
    const cells = new Int32Array(points.length)
    for (const [i, point] of points.entries()) {
      const cell = rowOf(point.lat) * COLUMNS + columnOf(point.lon)
      cells[i] = cell
      starts[cell]!++
    }
    // Counts become ends; filling from the back then turns the ends into starts.
    let end = 0
    for (let cell = 0; cell < starts.length; cell++) {
      end += starts[cell]!
      starts[cell] = end
    }
    this.points = new Array<Point>(points.length)
    for (let i = points.length - 1; i >= 0; i--) {
      const slot = starts[cells[i]!]! - 1
      starts[cells[i]!] = slot
      this.points[slot] = points[i]!
    }
  }

  within(centre: Centre, km: number): Hit[] {
    const limit = fromKm(km)
    const hits: Hit[] = []
    for (let ring = 0; ring < COLUMNS && ringDistance(centre, ring) <= limit; ring++) {
      this.visitRing(centre, ring, (point) => {
        const distance = distanceBetween(centre, point)
        if (distance <= limit) hits.push({ point, distance })
      })
    }
    return hits
  }

  /** The nearest first. */
  nearest(centre: Centre, k: number): Hit[] {
    const hits: Hit[] = []
    const limit = () => (hits.length < k ? Infinity : hits[k - 1]!.distance)
    for (let ring = 0; ring < COLUMNS && ringDistance(centre, ring) <= limit(); ring++) {
      this.visitRing(centre, ring, (point) => {
        const distance = distanceBetween(centre, point)
        if (distance <= limit()) insert(hits, { point, distance }, k)
      })
    }
    return hits
  }

  private visitRing(centre: Centre, ring: number, visit: (point: Point) => void): void {
    const top = centre.row - ring
    const bottom = centre.row + ring
    const left = centre.column - ring
    const right = centre.column + ring
    for (let row = Math.max(top, 0); row <= Math.min(bottom, ROWS - 1); row++) {
      if (row === top || row === bottom) {
        this.visitCells(row, Math.max(left, 0), Math.min(right, COLUMNS - 1), visit)
      } else {
        if (left >= 0) this.visitCells(row, left, left, visit)
        if (right < COLUMNS) this.visitCells(row, right, right, visit)
      }
    }
  }

  private visitCells(row: number, first: number, last: number, visit: (point: Point) => void): void {
    const end = this.starts[row * COLUMNS + last + 1]!
    for (let i = this.starts[row * COLUMNS + first]!; i < end; i++) visit(this.points[i]!)
  }
}

function isNearer(a: Hit, b: Hit): boolean {
  return a.distance < b.distance || (a.distance === b.distance && a.point.id < b.point.id)
}

/** Keeps `hits` sorted and no longer than `k`. */
function insert(hits: Hit[], hit: Hit, k: number): void {
  let at = hits.length
  while (at > 0 && isNearer(hit, hits[at - 1]!)) at--
  hits.splice(at, 0, hit)
  if (hits.length > k) hits.pop()
}

function drawCentre(rng: Rng): Centre {
  if (rng.below(8) === 0) {
    const lat = MIN_LAT + rng.float() * 30
    return toCentre(lat, MIN_LON + rng.float() * 40)
  }
  const near = points[rng.below(POOL_SIZE)]!
  const lat = near.lat + (rng.float() - 0.5) * 0.1
  return toCentre(lat, near.lon + (rng.float() - 0.5) * 0.1)
}

const points = makePool(POOL_SIZE, 3).map(toPoint)

run((i) => {
  const rng = new Rng(i)
  const maxFloor = 800 + rng.below(1200)
  const grid = new Grid(points.filter((point) => point.floorCents <= maxFloor))
  const hash = new Hash()
  for (let n = 0; n < SEARCHES; n++) {
    const centre = drawCentre(rng)
    const km = 0.5 + rng.float() * 4.5
    const k = 5 + rng.below(16)

    const around = grid.within(centre, km)
    let impressions = 0
    let totalKm = 0
    for (const { point, distance } of around) {
      impressions += point.impressions
      totalKm += toKm(distance)
    }
    hash.add(around.length)
    hash.add(impressions)
    hash.addFloat(totalKm)
    for (const { point, distance } of grid.nearest(centre, k)) {
      hash.add(point.id)
      hash.addFloat(toKm(distance))
    }
  }
  return hash.value
})
