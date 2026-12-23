import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { exp, ln } from '../../lib/ts/math.ts'
import { COUNTRIES, type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'

const CAMPAIGNS = 30
const CATEGORIES = 6
const MARKETS = 12
const KINDS = 4
const GROUPS = MARKETS * KINDS
const CENTS_PER_UNIT = 10_000
/** How often each person sees the network in a week. */
const FREQUENCY = 20

/** What people outside its home markets are worth to a campaign, against 1 at home. */
const ABROAD = 0.25

const CROWDING = 0.5
const CONCENTRATION = 0.2
const MISSING = 6

const MOVES = 320_000
const HOTTEST = 30
const COLDEST = 0.05
/** `exp` of less than this is as good as never. */
const HOPELESS = -30

type Group = {
  market: number
  people: number
  impressionsPerUnit: number
  /** Units that all campaigns can spend before they get in each other's way. */
  comfortable: number
  /** Most units per category. */
  categoryCap: number
}

type Campaign = {
  category: number
  budget: number
  /** Units it can spend in one market without a penalty. */
  marketLimit: number
  /** Value of a thousand people, by group. */
  values: number[]
  /** Least units, by market. */
  minimums: number[]
}

function makeGroups(pool: Screen[]): Group[] {
  const totals = Array.from({ length: GROUPS }, () => ({ screens: 0, audience: 0, floors: 0 }))
  for (const screen of pool) {
    const total = totals[COUNTRIES.indexOf(screen.country) * KINDS + (VENUES.indexOf(screen.venue) % KINDS)]!
    total.screens++
    total.audience += screen.weeklyImpressions
    total.floors += screen.floorCents
  }
  return totals.map(({ screens, audience, floors }, g) => {
    const price = Math.floor(floors / screens)
    const sellableCents = (audience * price) / 1000
    return {
      market: Math.floor(g / KINDS),
      people: audience / FREQUENCY,
      impressionsPerUnit: (CENTS_PER_UNIT / price) * 1000,
      comfortable: Math.floor(sellableCents / 4 / CENTS_PER_UNIT),
      categoryCap: Math.floor((sellableCents * 12) / 100 / CENTS_PER_UNIT),
    }
  })
}

function drawCampaign(rng: Rng): Campaign {
  const category = rng.below(CATEGORIES)
  const budget = 40 + rng.below(120)
  const kindValues = Array.from({ length: KINDS }, () => 0.5 + rng.float())
  const marketValues = Array.from({ length: MARKETS }, () => (rng.below(3) === 0 ? 1 : ABROAD))
  const values = Array.from({ length: GROUPS }, (_, g) => kindValues[g % KINDS]! * marketValues[Math.floor(g / KINDS)]!)
  const minimums = new Array<number>(MARKETS).fill(0)
  for (let n = 0; n < 3; n++) {
    const market = rng.below(MARKETS)
    minimums[market] = Math.floor((budget * (5 + rng.below(10))) / 100)
  }
  return { category, budget, marketLimit: Math.floor(budget / 4), values, minimums }
}

function valueOf(valuePerThousand: number, group: Group, units: number): number {
  const reached = group.people * (1 - exp(-(units * group.impressionsPerUnit) / group.people))
  return (valuePerThousand * reached) / 1000
}

function crowding(group: Group, units: number): number {
  const excess = Math.max(units - group.comfortable, 0)
  return CROWDING * excess * excess
}

function marketPenalty(campaign: Campaign, market: number, units: number): number {
  const excess = Math.max(units - campaign.marketLimit, 0)
  const missing = Math.max(campaign.minimums[market]! - units, 0)
  return CONCENTRATION * excess * excess + MISSING * missing
}

/** Units per campaign and group, with the totals that the limits and penalties need. */
class Plan {
  readonly units = new Int32Array(CAMPAIGNS * GROUPS)
  private readonly campaigns: Campaign[]
  private readonly groups: Group[]
  private readonly spent = new Int32Array(CAMPAIGNS)
  private readonly byGroup = new Int32Array(GROUPS)
  private readonly byCategory = new Int32Array(CATEGORIES * GROUPS)
  private readonly byMarket = new Int32Array(CAMPAIGNS * MARKETS)

  constructor(campaigns: Campaign[], groups: Group[]) {
    this.campaigns = campaigns
    this.groups = groups
  }

  unitsAt(c: number, g: number): number {
    return this.units[c * GROUPS + g]!
  }

  budgetLeft(c: number): number {
    return this.campaigns[c]!.budget - this.spent[c]!
  }

  roomInCategory(c: number, g: number): number {
    return this.groups[g]!.categoryCap - this.byCategory[this.campaigns[c]!.category * GROUPS + g]!
  }

  /** Units beyond the campaign's minimum in the market; negative if some are missing. */
  surplus(c: number, market: number): number {
    return this.byMarket[c * MARKETS + market]! - this.campaigns[c]!.minimums[market]!
  }

  /** What the score would gain from `delta` more units. */
  gain(c: number, g: number, delta: number): number {
    const campaign = this.campaigns[c]!
    const group = this.groups[g]!
    const value = campaign.values[g]!
    const units = this.unitsAt(c, g)
    const inGroup = this.byGroup[g]!
    const inMarket = this.byMarket[c * MARKETS + group.market]!
    return (
      valueOf(value, group, units + delta) -
      valueOf(value, group, units) -
      (crowding(group, inGroup + delta) - crowding(group, inGroup)) -
      (marketPenalty(campaign, group.market, inMarket + delta) - marketPenalty(campaign, group.market, inMarket))
    )
  }

  add(c: number, g: number, delta: number): void {
    this.units[c * GROUPS + g]! += delta
    this.spent[c]! += delta
    this.byGroup[g]! += delta
    this.byCategory[this.campaigns[c]!.category * GROUPS + g]! += delta
    this.byMarket[c * MARKETS + this.groups[g]!.market]! += delta
  }

  score(): number {
    let score = 0
    for (const [c, campaign] of this.campaigns.entries()) {
      for (const [g, group] of this.groups.entries()) score += valueOf(campaign.values[g]!, group, this.unitsAt(c, g))
      for (let market = 0; market < MARKETS; market++) {
        score -= marketPenalty(campaign, market, this.byMarket[c * MARKETS + market]!)
      }
    }
    for (const [g, group] of this.groups.entries()) score -= crowding(group, this.byGroup[g]!)
    return score
  }

  /** The group among those allowed where `delta` more units gain most. */
  bestGroup(c: number, delta: number, isAllowed: (group: Group, g: number) => boolean): number | undefined {
    let best: number | undefined
    let bestGain = 0
    for (const [g, group] of this.groups.entries()) {
      if (!isAllowed(group, g)) continue
      const gain = this.gain(c, g, delta)
      if (best === undefined || gain > bestGain) {
        best = g
        bestGain = gain
      }
    }
    return best
  }
}

function anneal(plan: Plan, rng: Rng): { score: number; kept: number } {
  const cooling = exp(ln(COLDEST / HOTTEST) / MOVES)
  let score = plan.score()
  let kept = 0
  let temperature = HOTTEST
  for (let move = 0; move < MOVES; move++) {
    temperature *= cooling
    const c = rng.below(CAMPAIGNS)
    const a = rng.below(GROUPS)
    const b = rng.below(GROUPS)
    const units = 1 + rng.below(4)
    const kind = rng.below(4)
    const takes = kind !== 1
    const adds = kind !== 0
    if ((takes && plan.unitsAt(c, a) < units) || (adds && plan.roomInCategory(c, b) < units)) continue
    if ((takes && adds && a === b) || (!takes && plan.budgetLeft(c) < units)) continue

    let change = 0
    if (takes) {
      change += plan.gain(c, a, -units)
      plan.add(c, a, -units)
    }
    if (adds) {
      change += plan.gain(c, b, units)
      plan.add(c, b, units)
    }
    if (change >= 0 || (change / temperature > HOPELESS && rng.float() < exp(change / temperature))) {
      score += change
      kept++
    } else {
      if (takes) plan.add(c, a, units)
      if (adds) plan.add(c, b, -units)
    }
  }
  return { score, kept }
}

/** Moves single units until every campaign has its minimums, or cannot; returns how many it moved. */
function repair(plan: Plan): number {
  let moved = 0
  for (let c = 0; c < CAMPAIGNS; c++) {
    for (let market = 0; market < MARKETS; market++) {
      while (plan.surplus(c, market) < 0 && moveInto(plan, c, market)) moved++
    }
  }
  return moved
}

/** Gives the campaign one more unit in the market; false if there is no room or nothing to spare. */
function moveInto(plan: Plan, c: number, market: number): boolean {
  const to = plan.bestGroup(c, 1, (group, g) => group.market === market && plan.roomInCategory(c, g) > 0)
  if (to === undefined) return false
  if (plan.budgetLeft(c) === 0) {
    const mayGive = (group: Group, g: number): boolean =>
      group.market !== market && plan.unitsAt(c, g) > 0 && plan.surplus(c, group.market) > 0
    const from = plan.bestGroup(c, -1, mayGive)
    if (from === undefined) return false
    plan.add(c, from, -1)
  }
  plan.add(c, to, 1)
  return true
}

const groups = makeGroups(makePool(1_000, 7))

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  const campaigns = Array.from({ length: CAMPAIGNS }, () => drawCampaign(rng))
  const plan = new Plan(campaigns, groups)
  const { score, kept } = anneal(plan, rng)
  const moved = repair(plan)
  let missing = 0
  for (let c = 0; c < CAMPAIGNS; c++) {
    for (let market = 0; market < MARKETS; market++) missing += Math.max(-plan.surplus(c, market), 0)
  }
  for (const units of plan.units) hash.add(units)
  hash.addFloat(score)
  hash.addFloat(plan.score())
  for (const n of [kept, moved, missing]) hash.add(n)
  return hash.value
})
