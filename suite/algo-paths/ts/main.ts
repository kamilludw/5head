import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const SIDE = 200
const JUNCTIONS = SIDE * SIDE
const SPACING = 250
const MAIN_EVERY = 20
const MAIN_PACE = 2

const DEPOTS = 3
const DESTINATIONS = 50
const PAIRS = 24

const UNREACHED = 2_147_483_647

type Road = { from: number; to: number; cost: number }

/** The roads that leave junction n are firstRoad[n] up to firstRoad[n + 1]. */
type Network = {
  x: Int32Array
  y: Int32Array
  firstRoad: Int32Array
  ends: Int32Array
  costs: Int32Array
}

/** The cheapest ways from one junction to all others. */
type Tree = { source: number; costs: Int32Array; previous: Int32Array }
type Route = { cost: number; settled: number; path: number[] }
type Entry = { priority: number; node: number }

function drawRoads(rng: Rng, x: Int32Array, y: Int32Array): Road[] {
  const roads: Road[] = []
  const connect = (a: number, b: number, missing: number, isMain: boolean) => {
    const fate = isMain ? missing : rng.below(20)
    if (fate < missing) return
    const pace = isMain ? MAIN_PACE : 3 + rng.below(4)
    const cost = Math.ceil(distanceBetween(x[a]! - x[b]!, y[a]! - y[b]!)) * pace
    if (fate !== 19) roads.push({ from: a, to: b, cost })
    if (fate !== 18) roads.push({ from: b, to: a, cost })
  }
  for (let row = 0; row < SIDE; row++) {
    for (let column = 0; column < SIDE; column++) {
      const node = row * SIDE + column
      const hasRight = column + 1 < SIDE
      const hasLower = row + 1 < SIDE
      if (hasRight) connect(node, node + 1, 3, row % MAIN_EVERY === 0)
      if (hasLower) connect(node, node + SIDE, 3, column % MAIN_EVERY === 0)
      if (hasRight && hasLower) connect(node, node + SIDE + 1, 17, false)
    }
  }
  return roads
}

function distanceBetween(dx: number, dy: number): number {
  return Math.sqrt(dx * dx + dy * dy)
}

function makeNetwork(): Network {
  const rng = new Rng(1)
  const x = new Int32Array(JUNCTIONS)
  const y = new Int32Array(JUNCTIONS)
  for (let node = 0; node < JUNCTIONS; node++) {
    x[node] = SPACING * (node % SIDE) + rng.below(151)
    y[node] = SPACING * Math.floor(node / SIDE) + rng.below(151)
  }
  const roads = drawRoads(rng, x, y)

  const firstRoad = new Int32Array(JUNCTIONS + 1)
  for (const { from } of roads) firstRoad[from + 1]!++
  for (let node = 0; node < JUNCTIONS; node++) firstRoad[node + 1]! += firstRoad[node]!
  const next = firstRoad.slice()
  const ends = new Int32Array(roads.length)
  const costs = new Int32Array(roads.length)
  for (const { from, to, cost } of roads) {
    const slot = next[from]!++
    ends[slot] = to
    costs[slot] = cost
  }
  return { x, y, firstRoad, ends, costs }
}

function isBefore(a: Entry, b: Entry): boolean {
  return a.priority < b.priority || (a.priority === b.priority && a.node < b.node)
}

/** A binary heap with the lowest entry on top. */
class Queue {
  private readonly items: Entry[] = []

  push(item: Entry): void {
    const { items } = this
    let i = items.length
    items.push(item)
    while (i > 0) {
      const parent = (i - 1) >> 1
      if (!isBefore(item, items[parent]!)) break
      items[i] = items[parent]!
      i = parent
    }
    items[i] = item
  }

  pop(): Entry | undefined {
    const { items } = this
    const top = items[0]
    const last = items.pop()
    if (last !== undefined && items.length > 0) this.siftDown(last)
    return top
  }

  /** Puts `item` in the place of the top and lets it sink. */
  private siftDown(item: Entry): void {
    const { items } = this
    let i = 0
    for (;;) {
      let child = 2 * i + 1
      if (child >= items.length) break
      if (child + 1 < items.length && isBefore(items[child + 1]!, items[child]!)) child++
      if (!isBefore(items[child]!, item)) break
      items[i] = items[child]!
      i = child
    }
    items[i] = item
  }
}

function dijkstra({ firstRoad, ends, costs: roadCosts }: Network, source: number): Tree {
  const costs = new Int32Array(JUNCTIONS).fill(UNREACHED)
  const previous = new Int32Array(JUNCTIONS)
  const queue = new Queue()
  costs[source] = 0
  queue.push({ priority: 0, node: source })
  for (let entry = queue.pop(); entry !== undefined; entry = queue.pop()) {
    const { priority: cost, node } = entry
    if (cost > costs[node]!) continue
    for (let road = firstRoad[node]!; road < firstRoad[node + 1]!; road++) {
      const end = ends[road]!
      const through = cost + roadCosts[road]!
      if (through >= costs[end]!) continue
      costs[end] = through
      previous[end] = node
      queue.push({ priority: through, node: end })
    }
  }
  return { source, costs, previous }
}

function aStar({ x, y, firstRoad, ends, costs: roadCosts }: Network, source: number, target: number): Route {
  const costs = new Int32Array(JUNCTIONS).fill(UNREACHED)
  const previous = new Int32Array(JUNCTIONS)
  const isSettled = new Uint8Array(JUNCTIONS)
  const bound = (node: number) => MAIN_PACE * Math.floor(distanceBetween(x[node]! - x[target]!, y[node]! - y[target]!))
  let settled = 0
  const queue = new Queue()
  costs[source] = 0
  queue.push({ priority: bound(source), node: source })
  for (let entry = queue.pop(); entry !== undefined; entry = queue.pop()) {
    const { node } = entry
    if (isSettled[node] === 1) continue
    isSettled[node] = 1
    settled++
    if (node === target) break
    for (let road = firstRoad[node]!; road < firstRoad[node + 1]!; road++) {
      const end = ends[road]!
      const through = costs[node]! + roadCosts[road]!
      if (through >= costs[end]!) continue
      costs[end] = through
      previous[end] = node
      queue.push({ priority: through + bound(end), node: end })
    }
  }
  return { cost: costs[target]!, settled, path: pathTo({ source, costs, previous }, target) }
}

/** From the source to the target, both included; empty if there is no way. */
function pathTo({ source, costs, previous }: Tree, target: number): number[] {
  if (costs[target] === UNREACHED) return []
  const path = [target]
  for (let node = target; node !== source; ) {
    node = previous[node]!
    path.push(node)
  }
  return path.reverse()
}

function hashPath(hash: Hash, path: number[]): void {
  hash.add(path.length)
  for (const node of path) hash.add(node)
}

const network = makeNetwork()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < DEPOTS; n++) {
    const tree = dijkstra(network, rng.below(JUNCTIONS))
    for (const cost of tree.costs) hash.add(cost)
    for (let k = 0; k < DESTINATIONS; k++) hashPath(hash, pathTo(tree, rng.below(JUNCTIONS)))
  }
  for (let n = 0; n < PAIRS; n++) {
    const source = rng.below(JUNCTIONS)
    const route = aStar(network, source, rng.below(JUNCTIONS))
    hash.add(route.cost)
    hash.add(route.settled)
    hashPath(hash, route.path)
  }
  return hash.value
})
