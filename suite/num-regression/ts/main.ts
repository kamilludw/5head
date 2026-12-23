import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { exp, ln } from '../../lib/ts/math.ts'

const TRAINING_ROWS = 50_000
const ROWS = 60_000
const EPOCHS = 4
const BINS = 10
const TAGS = 32
const NUMERIC_FEATURES = 2
/** Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen. */
const FIELD_SIZES = [12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000]
const FIRST_TAG = 1 + FIELD_SIZES.reduce((sum, size) => sum + size, 0)
const FEATURES = FIRST_TAG + TAGS + NUMERIC_FEATURES

type Entry = { feature: number; value: number }
type Evaluation = { logLoss: number; right: number }
type Bin = { rows: number; accepted: number; predicted: number }

function sigmoid(x: number): number {
  return 1 / (1 + exp(-x))
}

/** Row `r` has the entries `starts[r]` to `starts[r + 1]`. */
class SparseRows {
  readonly count: number
  readonly starts: Int32Array
  readonly features: Int32Array
  readonly values: Float64Array
  readonly accepted: Uint8Array

  constructor(rows: { entries: Entry[]; accepted: boolean }[]) {
    this.count = rows.length
    this.starts = new Int32Array(rows.length + 1)
    for (const [r, row] of rows.entries()) this.starts[r + 1] = this.starts[r]! + row.entries.length
    const entries = rows.flatMap((row) => row.entries)
    this.features = Int32Array.from(entries, (entry) => entry.feature)
    this.values = Float64Array.from(entries, (entry) => entry.value)
    this.accepted = Uint8Array.from(rows, (row) => (row.accepted ? 1 : 0))
  }
}

class Model {
  readonly weights = new Float64Array(FEATURES)

  predict(rows: SparseRows, row: number): number {
    const { starts, features, values } = rows
    let score = 0
    for (let k = starts[row]!; k < starts[row + 1]!; k++) score += this.weights[features[k]!]! * values[k]!
    return sigmoid(score)
  }

  learn(rows: SparseRows, row: number, rate: number, decay: number): void {
    const { starts, features, values, accepted } = rows
    const slope = this.predict(rows, row) - accepted[row]!
    for (let k = starts[row]!; k < starts[row + 1]!; k++) {
      const feature = features[k]!
      const weight = this.weights[feature]!
      this.weights[feature] = weight - rate * (slope * values[k]! + decay * weight)
    }
  }
}

function drawEntries(rng: Rng): Entry[] {
  const entries = [{ feature: 0, value: 1 }]
  let first = 1
  for (const size of FIELD_SIZES) {
    const u = rng.float()
    entries.push({ feature: first + Math.floor(u * u * size), value: 1 })
    first += size
  }
  const start = rng.below(TAGS)
  const count = rng.below(5)
  for (let k = 0; k < count; k++) entries.push({ feature: FIRST_TAG + ((start + 7 * k) % TAGS), value: 1 })
  for (let n = 0; n < NUMERIC_FEATURES; n++) entries.push({ feature: FIRST_TAG + TAGS + n, value: rng.float() * 2 - 1 })
  return entries
}

function makeRows(): SparseRows {
  const weightRng = new Rng(1)
  const hidden = Float64Array.from({ length: FEATURES }, () => (weightRng.float() + weightRng.float() + weightRng.float() - 1.5) * 1.2)
  const rng = new Rng(2)
  return new SparseRows(
    Array.from({ length: ROWS }, () => {
      const entries = drawEntries(rng)
      const score = entries.reduce((sum, { feature, value }) => sum + hidden[feature]! * value, 0)
      return { entries, accepted: rng.float() < sigmoid(score) }
    }),
  )
}

function shuffle(order: Int32Array, rng: Rng): void {
  for (let k = order.length - 1; k > 0; k--) {
    const other = rng.below(k + 1)
    const moved = order[k]!
    order[k] = order[other]!
    order[other] = moved
  }
}

function evaluate(model: Model, rows: SparseRows): Evaluation {
  let loss = 0
  let right = 0
  for (let row = TRAINING_ROWS; row < rows.count; row++) {
    const p = model.predict(rows, row)
    const accepted = rows.accepted[row] === 1
    loss -= ln(Math.max(accepted ? p : 1 - p, 1e-15))
    if (p >= 0.5 === accepted) right++
  }
  return { logLoss: loss / (rows.count - TRAINING_ROWS), right }
}

function calibrate(model: Model, rows: SparseRows): Bin[] {
  const bins = Array.from({ length: BINS }, () => ({ rows: 0, accepted: 0, predicted: 0 }))
  for (let row = TRAINING_ROWS; row < rows.count; row++) {
    const p = model.predict(rows, row)
    const bin = bins[Math.min(BINS - 1, Math.floor(p * BINS))]!
    bin.rows++
    bin.accepted += rows.accepted[row]!
    bin.predicted += p
  }
  return bins
}

const rows = makeRows()

run((i) => {
  const rng = new Rng(i)
  const startRate = 0.05 + rng.float() * 0.15
  const decay = rng.float() * 0.001
  const model = new Model()
  const order = Int32Array.from({ length: TRAINING_ROWS }, (_, row) => row)
  const hash = new Hash()
  let step = 0
  for (let epoch = 0; epoch < EPOCHS; epoch++) {
    shuffle(order, rng)
    for (const row of order) {
      model.learn(rows, row, startRate / (1 + step / TRAINING_ROWS), decay)
      step++
    }
    const { logLoss, right } = evaluate(model, rows)
    hash.addFloat(logLoss)
    hash.add(right)
  }
  for (const bin of calibrate(model, rows)) {
    hash.add(bin.rows)
    hash.add(bin.accepted)
    hash.addFloat(bin.predicted)
  }
  for (const weight of model.weights) hash.addFloat(weight)
  return hash.value
})
