import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const NODES = 300_000
const REWIRES = 40_000
const REPLACEMENTS = 4000
const SEARCHES = 60
const SEARCH_LIMIT = 1500
const WALK_STEPS = 50_000

class GraphNode {
  readonly id: number
  readonly score: number
  readonly neighbours: GraphNode[] = []
  /** The number of the last search that reached this node. */
  seenBy = 0

  constructor(id: number, score: number) {
    this.id = id
    this.score = score
  }
}

type Hub = { node: GraphNode; total: number }

/** The last neighbour moves into the gap. */
function removeNeighbour(node: GraphNode, neighbour: GraphNode): void {
  const { neighbours } = node
  const at = neighbours.indexOf(neighbour)
  const last = neighbours.pop()!
  if (at < neighbours.length) neighbours[at] = last
}

class Graph {
  readonly nodes: GraphNode[] = []
  links = 0
  nextId = 0
  private searches = 0

  constructor(size: number, rng: Rng) {
    for (let n = 0; n < size; n++) this.nodes.push(this.createNode(rng))
    for (const node of this.nodes) this.linkRandomly(node, 4, rng)
  }

  randomNode(rng: Rng): GraphNode {
    return this.nodes[rng.below(this.nodes.length)]!
  }

  rewire(rng: Rng): void {
    const node = this.randomNode(rng)
    if (node.neighbours.length === 0) return
    const old = node.neighbours[rng.below(node.neighbours.length)]!
    const target = this.randomNode(rng)
    this.unlink(node, old)
    this.link(node, target)
  }

  replace(place: number, rng: Rng): void {
    const old = this.nodes[place]!
    for (const neighbour of old.neighbours) removeNeighbour(neighbour, old)
    this.links -= old.neighbours.length
    const node = this.createNode(rng)
    this.nodes[place] = node
    this.linkRandomly(node, 8, rng)
  }

  /** Breadth first; stops at `limit` nodes. */
  search(start: GraphNode, limit: number): GraphNode[] {
    const search = ++this.searches
    start.seenBy = search
    const found = [start]
    for (const node of found) {
      for (const neighbour of node.neighbours) {
        if (neighbour.seenBy === search) continue
        neighbour.seenBy = search
        found.push(neighbour)
        if (found.length === limit) return found
      }
    }
    return found
  }

  private createNode(rng: Rng): GraphNode {
    return new GraphNode(this.nextId++, rng.below(1000))
  }

  private linkRandomly(node: GraphNode, times: number, rng: Rng): void {
    for (let n = 0; n < times; n++) this.link(node, this.randomNode(rng))
  }

  private link(a: GraphNode, b: GraphNode): void {
    if (a === b || a.neighbours.includes(b)) return
    a.neighbours.push(b)
    b.neighbours.push(a)
    this.links++
  }

  private unlink(a: GraphNode, b: GraphNode): void {
    removeNeighbour(a, b)
    removeNeighbour(b, a)
    this.links--
  }
}

/** The node whose neighbours have the highest total score. */
function findHub(nodes: GraphNode[]): Hub {
  let hub: Hub | undefined
  for (const node of nodes) {
    let total = 0
    for (const neighbour of node.neighbours) total += neighbour.score
    if (hub === undefined || total > hub.total || (total === hub.total && node.id < hub.node.id)) hub = { node, total }
  }
  return hub!
}

const graph = new Graph(NODES, new Rng(1))

run((i) => {
  const rng = new Rng(i + 10)
  const hash = new Hash()
  for (let n = 0; n < REWIRES; n++) graph.rewire(rng)
  for (let n = 0; n < REPLACEMENTS; n++) graph.replace(rng.below(NODES), rng)
  for (let n = 0; n < SEARCHES; n++) {
    const found = graph.search(graph.randomNode(rng), SEARCH_LIMIT)
    const hub = findHub(found)
    hash.add(found.length)
    hash.add(found.at(-1)!.id)
    hash.add(hub.node.id)
    hash.add(hub.total)
  }
  let node = graph.randomNode(rng)
  for (let step = 0; step < WALK_STEPS; step++) {
    const { neighbours } = node
    node = neighbours.length === 0 ? graph.randomNode(rng) : neighbours[rng.below(neighbours.length)]!
    hash.add(node.id)
  }
  hash.add(graph.links)
  hash.add(graph.nextId)
  return hash.value
})
