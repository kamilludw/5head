import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { ln } from '../../lib/ts/math.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

const AUDIENCE = 200_000
const WORDS = AUDIENCE / 32
const REGISTER_BITS = 12
const REGISTERS = 1 << REGISTER_BITS
const MAX_RANK = 32 - REGISTER_BITS + 1
/** HyperLogLog's bias correction, 0.7213 / (1 + 1.079 / REGISTERS). */
const ALPHA = 0.7211100396160289
const INVERSE_POWERS = Array.from({ length: MAX_RANK + 1 }, (_, rank) => 1 / (1 << rank))
const TOP_FREQUENCY = 10

/** Who saw one screen: exactly, and as a sketch. */
type Panel = { viewers: Uint32Array; sketch: Uint8Array }

function popcount(word: number): number {
  let n = word - ((word >>> 1) & 0x55555555)
  n = (n & 0x33333333) + ((n >>> 2) & 0x33333333)
  n = (n + (n >>> 4)) & 0x0f0f0f0f
  return Math.imul(n, 0x01010101) >>> 24
}

function trailingZeros(word: number): number {
  return 31 - Math.clz32(word & -word)
}

/** The murmur3 finaliser. */
function mix(n: number): number {
  let h = n
  h = Math.imul(h ^ (h >>> 16), 0x85ebca6b)
  h = Math.imul(h ^ (h >>> 13), 0xc2b2ae35)
  return (h ^ (h >>> 16)) >>> 0
}

function makePanel(screen: Screen): Panel {
  const rng = new Rng(screen.id)
  const viewers = new Uint32Array(WORDS)
  const sketch = new Uint8Array(REGISTERS)
  const contacts = Math.floor(screen.weeklyImpressions / 4)
  for (let n = 0; n < contacts; n++) {
    const u = rng.float()
    const person = Math.floor(u * u * AUDIENCE)
    viewers[person >>> 5]! |= 1 << (person & 31)
    const hash = mix(person + 1)
    const register = hash >>> (32 - REGISTER_BITS)
    // The guard bit ends the run of zeros where the hash does.
    const rank = Math.clz32((hash << REGISTER_BITS) | (1 << (REGISTER_BITS - 1))) + 1
    sketch[register] = Math.max(sketch[register]!, rank)
  }
  return { viewers, sketch }
}

/** The exact reach after each screen of the plan. */
function reachCurve(plan: Panel[]): number[] {
  const union = new Uint32Array(WORDS)
  return plan.map(({ viewers }) => {
    let reach = 0
    for (let w = 0; w < WORDS; w++) {
      const word = union[w]! | viewers[w]!
      union[w] = word
      reach += popcount(word)
    }
    return reach
  })
}

/** How many people saw the plan once, twice, and so on; the last entry is `TOP_FREQUENCY` or more. */
function frequencies(plan: Panel[]): number[] {
  const contacts = new Uint8Array(AUDIENCE)
  for (const { viewers } of plan) {
    for (let w = 0; w < WORDS; w++) {
      for (let word = viewers[w]!; word !== 0; word &= word - 1) contacts[w * 32 + trailingZeros(word)]!++
    }
  }
  const people = new Array<number>(TOP_FREQUENCY + 1).fill(0)
  for (const n of contacts) people[Math.min(n, TOP_FREQUENCY)]!++
  return people.slice(1)
}

function estimateReach(plan: Panel[]): number {
  const union = new Uint8Array(REGISTERS)
  for (const { sketch } of plan) {
    for (let r = 0; r < REGISTERS; r++) union[r] = Math.max(union[r]!, sketch[r]!)
  }
  let sum = 0
  let zeros = 0
  for (const rank of union) {
    sum += INVERSE_POWERS[rank]!
    if (rank === 0) zeros++
  }
  const estimate = (ALPHA * REGISTERS * REGISTERS) / sum
  return estimate <= 2.5 * REGISTERS && zeros > 0 ? REGISTERS * ln(REGISTERS / zeros) : estimate
}

function drawPlan(rng: Rng, panels: Panel[]): Panel[] {
  const size = 6 + rng.below(15)
  const chosen: number[] = []
  while (chosen.length < size) {
    const screen = rng.below(panels.length)
    if (!chosen.includes(screen)) chosen.push(screen)
  }
  return chosen.map((screen) => panels[screen]!)
}

const panels = makePool(400, 2).map(makePanel)

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < 24; n++) {
    const plan = drawPlan(rng, panels)
    for (const reach of reachCurve(plan)) hash.add(reach)
    for (const people of frequencies(plan)) hash.add(people)
    hash.addFloat(estimateReach(plan))
  }
  return hash.value
})
