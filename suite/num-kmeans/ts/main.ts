import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const DIMENSIONS = 8
const POINTS = 60_000
const CENTRES = 24
const CLUSTERS = 16
const STEPS = 10

/** Point p has the coordinates p * DIMENSIONS up to (p + 1) * DIMENSIONS. Centroids are stored in the same way. */
function makePoints(): Float64Array {
  const rng = new Rng(1)
  const centres = Float64Array.from({ length: CENTRES * DIMENSIONS }, () => rng.float() * 10)
  const points = new Float64Array(POINTS * DIMENSIONS)
  for (let p = 0; p < POINTS; p++) {
    const centre = rng.below(CENTRES)
    for (let d = 0; d < DIMENSIONS; d++) {
      const noise = (rng.float() + rng.float() + rng.float() - 1.5) * 2
      points[p * DIMENSIONS + d] = centres[centre * DIMENSIONS + d]! + noise
    }
  }
  return points
}

function chooseStart(rng: Rng, points: Float64Array): Float64Array {
  const chosen: number[] = []
  while (chosen.length < CLUSTERS) {
    const p = rng.below(POINTS)
    if (!chosen.includes(p)) chosen.push(p)
  }
  const centroids = new Float64Array(CLUSTERS * DIMENSIONS)
  for (const [c, p] of chosen.entries()) {
    for (let d = 0; d < DIMENSIONS; d++) centroids[c * DIMENSIONS + d] = points[p * DIMENSIONS + d]!
  }
  return centroids
}

function squaredDistance(points: Float64Array, p: number, centroids: Float64Array, c: number): number {
  let sum = 0
  for (let d = 0; d < DIMENSIONS; d++) {
    const delta = points[p * DIMENSIONS + d]! - centroids[c * DIMENSIONS + d]!
    sum += delta * delta
  }
  return sum
}

/** Updates the cluster of every point; returns the sum of the squared distances and the number of changes. */
function assign(points: Float64Array, centroids: Float64Array, clusters: Int32Array): { total: number; changes: number } {
  let total = 0
  let changes = 0
  for (let p = 0; p < POINTS; p++) {
    let nearest = 0
    let least = Infinity
    for (let c = 0; c < CLUSTERS; c++) {
      const distance = squaredDistance(points, p, centroids, c)
      if (distance < least) {
        least = distance
        nearest = c
      }
    }
    total += least
    if (clusters[p] !== nearest) {
      clusters[p] = nearest
      changes++
    }
  }
  return { total, changes }
}

/** Moves the centroids; returns the number of points in each cluster. */
function moveCentroids(points: Float64Array, clusters: Int32Array, centroids: Float64Array): Int32Array {
  const sums = new Float64Array(CLUSTERS * DIMENSIONS)
  const counts = new Int32Array(CLUSTERS)
  for (let p = 0; p < POINTS; p++) {
    const c = clusters[p]!
    counts[c]!++
    for (let d = 0; d < DIMENSIONS; d++) sums[c * DIMENSIONS + d]! += points[p * DIMENSIONS + d]!
  }
  for (let c = 0; c < CLUSTERS; c++) {
    const count = counts[c]!
    if (count === 0) continue
    for (let d = 0; d < DIMENSIONS; d++) centroids[c * DIMENSIONS + d] = sums[c * DIMENSIONS + d]! / count
  }
  return counts
}

const points = makePoints()

run((i) => {
  const hash = new Hash()
  const centroids = chooseStart(new Rng(i), points)
  const clusters = new Int32Array(POINTS)
  let counts: Int32Array = new Int32Array(CLUSTERS)
  for (let step = 0; step < STEPS; step++) {
    const { total, changes } = assign(points, centroids, clusters)
    counts = moveCentroids(points, clusters, centroids)
    hash.addFloat(total)
    hash.add(changes)
  }
  for (const x of centroids) hash.addFloat(x)
  for (const count of counts) hash.add(count)
  for (const c of clusters) hash.add(c)
  return hash.value
})
