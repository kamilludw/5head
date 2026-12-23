import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, VENUES, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const DAYPART_STARTS = [0, 6, 10, 16, 20]
const CAMPAIGNS = 60
/** Impressions are allocated in blocks of this many. */
const BLOCK = 1000

/** A screen in one daypart, with the blocks a week holds. */
type Slot = { screen: Screen; daypart: number; capacity: number }

type Campaign = {
  id: number
  goal: number
  countries: Set<string>
  /** What a block on each targeted venue costs on top of the screen's own price. */
  venuePenalties: Map<string, number>
  /** Bit d is set if daypart d is targeted. */
  dayparts: number
  category: number
}

type Row = { slot: Slot; blocks: number }
type Allocation = { campaign: Campaign; delivered: number; shortfall: number; cost: number; rows: Row[] }

type Edge = { to: number; residual: number; cost: number }

/** Edges are stored in pairs: edge `e ^ 1` is the reverse of edge `e` and holds its flow. */
class FlowNetwork {
  private readonly edges: Edge[] = []
  private readonly adjacency: number[][]
  private readonly potentials: number[]
  private levels: number[] = []
  /** Per node, the first edge that the current blocking flow has not used up. */
  private nextEdge: number[] = []

  constructor(nodes: number) {
    this.adjacency = Array.from({ length: nodes }, () => [])
    this.potentials = new Array<number>(nodes).fill(0)
  }

  addEdge(from: number, to: number, capacity: number, cost: number): number {
    const id = this.edges.length
    this.edges.push({ to, residual: capacity, cost }, { to: from, residual: 0, cost: -cost })
    this.adjacency[from]!.push(id)
    this.adjacency[to]!.push(id + 1)
    return id
  }

  flowOf(edge: number): number {
    return this.edges[edge ^ 1]!.residual
  }

  /** Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative. */
  minCostMaxFlow(source: number, sink: number): { flow: number; cost: number } {
    let flow = 0
    let cost = 0
    while (this.raisePotentials(source, sink)) {
      let pushed = 0
      while (this.assignLevels(source, sink)) {
        this.nextEdge = new Array<number>(this.adjacency.length).fill(0)
        pushed += this.push(source, sink, Number.MAX_SAFE_INTEGER)
      }
      flow += pushed
      cost += pushed * (this.potentials[sink]! - this.potentials[source]!)
    }
    return { flow, cost }
  }

  private reducedCost(from: number, edge: Edge): number {
    return edge.cost + this.potentials[from]! - this.potentials[edge.to]!
  }

  /** Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach. */
  private raisePotentials(source: number, sink: number): boolean {
    const distances = new Array<number>(this.adjacency.length).fill(Number.MAX_SAFE_INTEGER)
    distances[source] = 0
    const buckets: number[][] = [[source]]
    for (let distance = 0; distance < buckets.length && distance < distances[sink]!; distance++) {
      // The bucket grows during the loop when an edge is free.
      for (const node of buckets[distance]!) {
        if (distances[node] !== distance) continue
        for (const id of this.adjacency[node]!) {
          const edge = this.edges[id]!
          if (edge.residual === 0) continue
          const next = distance + this.reducedCost(node, edge)
          if (next >= distances[edge.to]!) continue
          distances[edge.to] = next
          while (buckets.length <= next) buckets.push([])
          buckets[next]!.push(edge.to)
        }
      }
    }
    const limit = distances[sink]!
    if (limit === Number.MAX_SAFE_INTEGER) return false
    for (let node = 0; node < distances.length; node++) this.potentials[node]! += Math.min(distances[node]!, limit)
    return true
  }

  /** Numbers the nodes by steps from the source over free edges. False if none lead to the sink. */
  private assignLevels(source: number, sink: number): boolean {
    this.levels = new Array<number>(this.adjacency.length).fill(-1)
    this.levels[source] = 0
    const queue = [source]
    for (const node of queue) {
      for (const id of this.adjacency[node]!) {
        const edge = this.edges[id]!
        if (edge.residual === 0 || this.levels[edge.to] !== -1 || this.reducedCost(node, edge) !== 0) continue
        this.levels[edge.to] = this.levels[node]! + 1
        queue.push(edge.to)
      }
    }
    return this.levels[sink] !== -1
  }

  /** Sends up to `limit` from `node` to the sink along free edges, one level at a time. */
  private push(node: number, sink: number, limit: number): number {
    if (node === sink) return limit
    const ids = this.adjacency[node]!
    let pushed = 0
    for (; this.nextEdge[node]! < ids.length; this.nextEdge[node]!++) {
      const id = ids[this.nextEdge[node]!]!
      const edge = this.edges[id]!
      if (edge.residual === 0 || this.levels[edge.to] !== this.levels[node]! + 1 || this.reducedCost(node, edge) !== 0) continue
      const amount = this.push(edge.to, sink, Math.min(limit - pushed, edge.residual))
      edge.residual -= amount
      this.edges[id ^ 1]!.residual += amount
      pushed += amount
      if (pushed === limit) break
    }
    return pushed
  }
}

function makeSlots(pool: Screen[]): Slot[] {
  return pool.flatMap((screen) => {
    const impressions = new Array<number>(DAYPART_STARTS.length).fill(0)
    for (const [h, expected] of hourlyImpressions(screen).entries()) {
      impressions[DAYPART_STARTS.findLastIndex((start) => start <= h % 24)]! += expected
    }
    return impressions.map((total, daypart) => ({ screen, daypart, capacity: Math.floor(total / BLOCK) })).filter((slot) => slot.capacity > 0)
  })
}

function drawCampaign(rng: Rng, id: number): Campaign {
  const goal = 100 + rng.below(900)
  const countries = new Set(COUNTRIES.filter(() => rng.below(4) === 0))
  const venuePenalties = new Map<string, number>()
  for (const venue of VENUES) {
    const penalty = rng.below(12)
    if (penalty < 8) venuePenalties.set(venue, penalty)
  }
  return { id, goal, countries, venuePenalties, dayparts: 1 + rng.below(31), category: rng.below(24) }
}

/** The cost of a block of this slot for the campaign, or undefined if it is not targeted. */
function blockCost(campaign: Campaign, { screen, daypart }: Slot): number | undefined {
  if (((campaign.dayparts >>> daypart) & 1) === 0 || ((screen.blockedCategories >>> campaign.category) & 1) === 1) return undefined
  if (!campaign.countries.has(screen.country)) return undefined
  const penalty = campaign.venuePenalties.get(screen.venue)
  return penalty === undefined ? undefined : 1 + Math.floor(screen.floorCents / 200) + penalty
}

function allocate(campaigns: Campaign[], slots: Slot[], freeBlocks: number[]): { blocks: number; cost: number; allocations: Allocation[] } {
  const source = 0
  const sink = 1
  const firstCampaign = 2
  const firstSlot = firstCampaign + campaigns.length
  const network = new FlowNetwork(firstSlot + slots.length)
  for (const [s, free] of freeBlocks.entries()) network.addEdge(firstSlot + s, sink, free, 0)
  const offers = campaigns.map((campaign, c) => {
    network.addEdge(source, firstCampaign + c, campaign.goal, 0)
    const eligible: { slot: Slot; cost: number; edge: number }[] = []
    for (const [s, slot] of slots.entries()) {
      const cost = blockCost(campaign, slot)
      if (cost === undefined) continue
      eligible.push({ slot, cost, edge: network.addEdge(firstCampaign + c, firstSlot + s, campaign.goal, cost) })
    }
    return eligible
  })

  const { flow, cost } = network.minCostMaxFlow(source, sink)

  const allocations = campaigns.map((campaign, c) => {
    const allocation: Allocation = { campaign, delivered: 0, shortfall: campaign.goal, cost: 0, rows: [] }
    for (const offer of offers[c]!) {
      const blocks = network.flowOf(offer.edge)
      if (blocks === 0) continue
      allocation.delivered += blocks
      allocation.shortfall -= blocks
      allocation.cost += blocks * offer.cost
      allocation.rows.push({ slot: offer.slot, blocks })
    }
    allocation.rows.sort((a, b) => b.blocks - a.blocks || a.slot.screen.id - b.slot.screen.id || a.slot.daypart - b.slot.daypart)
    return allocation
  })
  allocations.sort((a, b) => b.shortfall - a.shortfall || a.campaign.id - b.campaign.id)
  return { blocks: flow, cost, allocations }
}

const slots = makeSlots(makePool(600, 4))

run((i) => {
  const rng = new Rng(i)
  const freeBlocks = slots.map(({ capacity }) => capacity - Math.floor((capacity * rng.below(60)) / 100))
  const campaigns = Array.from({ length: CAMPAIGNS }, (_, c) => drawCampaign(rng, c + 1))
  const { blocks, cost, allocations } = allocate(campaigns, slots, freeBlocks)

  const hash = new Hash()
  hash.add(blocks)
  hash.add(cost)
  for (const { campaign, delivered, shortfall, cost, rows } of allocations) {
    hash.add(campaign.id)
    hash.add(delivered)
    hash.add(shortfall)
    hash.add(new Set(rows.map(({ slot }) => slot.screen.id)).size)
    hash.addFloat(delivered === 0 ? 0 : cost / delivered)
    for (const { slot, blocks } of rows) {
      hash.add(slot.screen.id)
      hash.add(slot.daypart)
      hash.add(blocks)
    }
  }
  return hash.value
})
