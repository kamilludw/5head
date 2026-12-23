import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makePool } from '../../lib/ts/pool.ts'

const INSTANCES = 250
const NODE_LIMIT = 2_000
const ADVERTISERS = 16
/** The categories used here; few, so that they get in each other's way. */
const CATEGORIES = 12
const SECONDS = [10, 10, 10, 15, 15, 20]
/** A creative may leave this much of its slot unused. */
const SLACK_SECONDS = 5
const NONE = -1

type Creative = {
  advertiser: number
  category: number
  seconds: number
  /** Most and least plays in one pass of the loop. */
  most: number
  least: number
}

/** A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits an integer. */
type Loop = {
  slotSeconds: number[]
  creatives: Creative[]
  /** Bit c is set if category c may not run on this screen. */
  blockedCategories: number
  /** Pairs of categories that may not share a loop. */
  exclusions: [number, number][]
  pins: { slot: number; creative: number }[]
}

type Outcome = 'solved' | 'infeasible' | 'gaveUp'
const OUTCOMES: Outcome[] = ['solved', 'infeasible', 'gaveUp']

function fits(creative: Creative, slotSeconds: number): boolean {
  return creative.seconds <= slotSeconds && slotSeconds <= creative.seconds + SLACK_SECONDS
}

function drawLoop(rng: Rng, blockedCategories: number): Loop {
  const slotSeconds = Array.from({ length: 20 + rng.below(9) }, () => SECONDS[rng.below(SECONDS.length)]!)
  const loopsPerHour = Math.floor(3600 / slotSeconds.reduce((a, b) => a + b, 0))
  const categories = Array.from({ length: ADVERTISERS }, () => rng.below(CATEGORIES))
  const creatives = Array.from({ length: 24 + rng.below(9) }, () => {
    const advertiser = rng.below(ADVERTISERS)
    const seconds = SECONDS[rng.below(SECONDS.length)]!
    const most = Math.floor((10 + rng.below(30)) / loopsPerHour)
    const guaranteed = Math.max(rng.below(8) - 5, 0)
    const category = categories[advertiser]!
    // Nobody guarantees plays that a cap or the screen forbids.
    const least = ((blockedCategories >>> category) & 1) === 1 ? 0 : Math.min(guaranteed, most)
    return { advertiser, category, seconds, most, least }
  })
  const exclusions = Array.from({ length: 2 }, (): [number, number] => {
    const category = rng.below(CATEGORIES)
    return [category, (category + 1 + rng.below(CATEGORIES - 1)) % CATEGORIES]
  })
  const pins: Loop['pins'] = []
  for (let n = rng.below(4); n > 0; n--) {
    const creative = rng.below(creatives.length)
    const slot = rng.below(slotSeconds.length)
    if (fits(creatives[creative]!, slotSeconds[slot]!) && !pins.some((pin) => pin.slot === slot)) pins.push({ slot, creative })
  }
  return { slotSeconds, creatives, blockedCategories, exclusions, pins }
}

function countBits(x: number): number {
  let n = x - ((x >>> 1) & 0x55555555)
  n = (n & 0x33333333) + ((n >>> 2) & 0x33333333)
  n = (n + (n >>> 4)) & 0x0f0f0f0f
  return Math.imul(n, 0x01010101) >>> 24
}

function lowestBit(x: number): number {
  return 31 - Math.clz32(x & -x)
}

/** The set of creatives that `test` accepts, as bits. */
function setOf(creatives: Creative[], test: (creative: Creative) => boolean): number {
  return creatives.reduce((set, creative, c) => (test(creative) ? set | (1 << c) : set), 0)
}

function excludes([a, b]: [number, number], x: number, y: number): boolean {
  return (a === x && b === y) || (a === y && b === x)
}

/** Backtracking with forward checking: every open slot keeps the set of creatives that may still go there. */
class Solver {
  nodes = 0
  /** Creative in each slot, or NONE. */
  readonly placed: Int32Array
  private readonly creatives: Creative[]
  private readonly pins: Loop['pins']
  private readonly domains: Int32Array
  private readonly plays: Int32Array
  /** Domains as they were before each change, to undo it. */
  private readonly trail: { slot: number; domain: number }[] = []
  /** For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop. */
  private readonly sameCategory: number[]
  private readonly sameAdvertiser: number[]
  private readonly excluded: number[]

  constructor({ slotSeconds, creatives, blockedCategories, exclusions, pins }: Loop) {
    this.creatives = creatives
    this.pins = pins
    this.placed = new Int32Array(slotSeconds.length).fill(NONE)
    this.plays = new Int32Array(creatives.length)
    this.domains = Int32Array.from(slotSeconds, (seconds) =>
      setOf(creatives, (c) => c.most > 0 && fits(c, seconds) && ((blockedCategories >>> c.category) & 1) === 0),
    )
    this.sameCategory = creatives.map((a) => setOf(creatives, (b) => a.category === b.category))
    this.sameAdvertiser = creatives.map((a) => setOf(creatives, (b) => a.advertiser === b.advertiser))
    this.excluded = creatives.map((a) =>
      setOf(creatives, (b) => exclusions.some((pair) => excludes(pair, a.category, b.category))),
    )
  }

  solve(): Outcome {
    for (const { slot, creative } of this.pins) {
      if (((this.domains[slot]! >>> creative) & 1) === 0 || !this.place(slot, creative)) return 'infeasible'
    }
    return this.meetsMinimums() ? this.search() : 'infeasible'
  }

  private search(): Outcome {
    const slot = this.tightestSlot()
    if (slot === NONE) return 'solved'
    const domain = this.domains[slot]!
    const owed = this.owedCreatives()
    for (const choices of [domain & owed, domain & ~owed]) {
      for (let rest = choices; rest !== 0; rest &= rest - 1) {
        if (this.nodes === NODE_LIMIT) return 'gaveUp'
        this.nodes++
        const mark = this.trail.length
        const creative = lowestBit(rest)
        if (this.place(slot, creative) && this.meetsMinimums()) {
          const outcome = this.search()
          if (outcome !== 'infeasible') return outcome
        }
        this.undo(slot, creative, mark)
      }
    }
    return 'infeasible'
  }

  /** The open slot with the fewest candidates; the first of equals. */
  private tightestSlot(): number {
    let best = NONE
    let fewest = 33
    for (let slot = 0; slot < this.placed.length; slot++) {
      if (this.placed[slot] !== NONE) continue
      const count = countBits(this.domains[slot]!)
      if (count < fewest) {
        best = slot
        fewest = count
      }
    }
    return best
  }

  private owedCreatives(): number {
    let owed = 0
    for (let c = 0; c < this.creatives.length; c++) {
      if (this.plays[c]! < this.creatives[c]!.least) owed |= 1 << c
    }
    return owed
  }

  /** Fills a slot and narrows the open ones; false if one of them has no candidate left. */
  private place(slot: number, c: number): boolean {
    const size = this.placed.length
    this.placed[slot] = c
    this.plays[c]!++
    const usedUp = this.plays[c] === this.creatives[c]!.most ? 1 << c : 0
    for (let other = 0; other < size; other++) {
      if (this.placed[other] !== NONE) continue
      const apart = Math.abs(slot - other)
      const distance = Math.min(apart, size - apart)
      let barred = usedUp | this.excluded[c]!
      if (distance === 1) barred |= this.sameCategory[c]!
      if (distance <= 2) barred |= this.sameAdvertiser[c]!
      const domain = this.domains[other]!
      if ((domain & barred) === 0) continue
      this.trail.push({ slot: other, domain })
      this.domains[other] = domain & ~barred
      if (this.domains[other] === 0) return false
    }
    return true
  }

  private undo(slot: number, creative: number, mark: number): void {
    while (this.trail.length > mark) {
      const { slot: other, domain } = this.trail.pop()!
      this.domains[other] = domain
    }
    this.plays[creative]!--
    this.placed[slot] = NONE
  }

  /** Whether the open slots still have room for every play that is owed. */
  private meetsMinimums(): boolean {
    let open = 0
    for (const c of this.placed) if (c === NONE) open++
    let totalOwed = 0
    for (let c = 0; c < this.creatives.length; c++) {
      const owed = this.creatives[c]!.least - this.plays[c]!
      if (owed <= 0) continue
      totalOwed += owed
      let candidates = 0
      for (let slot = 0; slot < this.placed.length; slot++) {
        if (this.placed[slot] === NONE) candidates += (this.domains[slot]! >>> c) & 1
      }
      if (candidates < owed) return false
    }
    return totalOwed <= open
  }
}

const pool = makePool(2_000, 5)

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < INSTANCES; n++) {
    const solver = new Solver(drawLoop(rng, pool[rng.below(pool.length)]!.blockedCategories))
    const outcome = solver.solve()
    hash.add(OUTCOMES.indexOf(outcome))
    hash.add(solver.nodes)
    if (outcome === 'solved') for (const creative of solver.placed) hash.add(creative)
  }
  return hash.value
})
