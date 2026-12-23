import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const GRAPHS = 4
const JOBS = 3_000
const WORKERS = 16
const FAILURES = 12
const LONGEST_JOB = 60
const REACH = 200
const COOL_DOWN = 5

type Job = {
  id: number
  duration: number
  dependencies: number[]
  successors: number[]
}

function drawJobs(rng: Rng): Job[] {
  const jobs = Array.from({ length: JOBS }, (_, id): Job => {
    return { id, duration: 1 + rng.below(LONGEST_JOB), dependencies: [], successors: [] }
  })
  const order = jobs.map((job) => job.id)
  for (let k = JOBS - 1; k > 0; k--) {
    const other = rng.below(k + 1)
    const id = order[k]!
    order[k] = order[other]!
    order[other] = id
  }
  for (let k = 1; k < JOBS; k++) {
    const job = jobs[order[k]!]!
    for (let n = rng.below(5); n > 0; n--) {
      const dependency = order[k - 1 - rng.below(Math.min(k, REACH))]!
      if (job.dependencies.includes(dependency)) continue
      job.dependencies.push(dependency)
      jobs[dependency]!.successors.push(job.id)
    }
  }
  return jobs
}

function topologicalOrder(jobs: Job[]): number[] {
  const missing = jobs.map((job) => job.dependencies.length)
  const order = jobs.filter((job) => job.dependencies.length === 0).map((job) => job.id)
  // The queue is the part of `order` that this loop has not reached.
  for (const id of order) {
    for (const successor of jobs[id]!.successors) {
      missing[successor]!--
      if (missing[successor] === 0) order.push(successor)
    }
  }
  return order
}

/** For each job, the longest path from its start to the end of the graph. */
function rankJobs(jobs: Job[]): number[] {
  const ranks = new Array<number>(jobs.length).fill(0)
  for (const id of topologicalOrder(jobs).reverse()) {
    const { duration, successors } = jobs[id]!
    let longest = 0
    for (const successor of successors) longest = Math.max(longest, ranks[successor]!)
    ranks[id] = duration + longest
  }
  return ranks
}

function criticalPath(jobs: Job[], ranks: number[]): number[] {
  const byRank = (a: number, b: number) => ranks[b]! - ranks[a]! || a - b
  const path: number[] = []
  let choices = jobs.map((job) => job.id)
  while (choices.length > 0) {
    const next = choices.reduce((best, id) => (byRank(id, best) < 0 ? id : best))
    path.push(next)
    choices = jobs[next]!.successors
  }
  return path
}

/** A binary heap with the item that sorts first on top. */
class Heap<T> {
  private readonly items: T[] = []
  private readonly compare: (a: T, b: T) => number

  constructor(compare: (a: T, b: T) => number) {
    this.compare = compare
  }

  peek(): T | undefined {
    return this.items[0]
  }

  push(item: T): void {
    const { items } = this
    let at = items.length
    items.push(item)
    while (at > 0) {
      const parent = (at - 1) >> 1
      if (this.compare(item, items[parent]!) >= 0) break
      items[at] = items[parent]!
      at = parent
    }
    items[at] = item
  }

  pop(): T | undefined {
    const { items } = this
    const top = items[0]
    const last = items.pop()
    if (last === undefined || items.length === 0) return top
    let at = 0
    while (true) {
      let child = 2 * at + 1
      if (child >= items.length) break
      if (child + 1 < items.length && this.compare(items[child + 1]!, items[child]!) < 0) child++
      if (this.compare(last, items[child]!) <= 0) break
      items[at] = items[child]!
      at = child
    }
    items[at] = last
    return top
  }
}

type Placement = { worker: number; start: number; end: number }
/** `job` is undefined for the lost run of a job that failed. */
type Slot = { start: number; end: number; job: number | undefined }

function firstSlotEndingAfter(slots: Slot[], minute: number): number {
  let low = 0
  let high = slots.length
  while (low < high) {
    const middle = (low + high) >> 1
    if (slots[middle]!.end > minute) high = middle
    else low = middle + 1
  }
  return low
}

class Plan {
  /** Where each job runs. */
  readonly placements: Placement[]
  private readonly jobs: Job[]
  private readonly ranks: number[]
  /** The slots of each worker, by time. */
  private readonly timelines: Slot[][] = Array.from({ length: WORKERS }, () => [])

  constructor(jobs: Job[], ranks: number[]) {
    this.jobs = jobs
    this.ranks = ranks
    this.placements = jobs.map(() => ({ worker: 0, start: 0, end: 0 }))
    this.scheduleAll()
  }

  get length(): number {
    return this.placements.reduce((longest, { end }) => Math.max(longest, end), 0)
  }

  private byRank = (a: number, b: number): number => this.ranks[b]! - this.ranks[a]! || a - b

  private scheduleAll(): void {
    const missing = this.jobs.map((job) => job.dependencies.length)
    const ready = new Heap<number>(this.byRank)
    const running = new Heap<{ end: number; worker: number; job: Job }>((a, b) => a.end - b.end || a.worker - b.worker)
    const free = new Heap<number>((a, b) => a - b)
    for (const job of this.jobs) if (job.dependencies.length === 0) ready.push(job.id)
    for (let worker = 0; worker < WORKERS; worker++) free.push(worker)
    let now = 0
    while (true) {
      while (ready.peek() !== undefined && free.peek() !== undefined) {
        const job = this.jobs[ready.pop()!]!
        const worker = free.pop()!
        const end = now + job.duration
        this.timelines[worker]!.push({ start: now, end, job: job.id })
        this.placements[job.id] = { worker, start: now, end }
        running.push({ end, worker, job })
      }
      const next = running.peek()
      if (next === undefined) return
      now = next.end
      while (running.peek()?.end === now) {
        const { worker, job } = running.pop()!
        free.push(worker)
        for (const successor of job.successors) {
          missing[successor]!--
          if (missing[successor] === 0) ready.push(successor)
        }
      }
    }
  }

  /** Fails what the worker runs now. Returns the jobs that were planned again; the one that failed is the first. */
  fail(worker: number, now: number): number[] {
    const running = this.timelines[worker]!.find((slot) => slot.start <= now && now < slot.end)
    if (running?.job === undefined) return []
    const affected = this.withDependants(running.job)
    running.job = undefined
    running.end = now
    const leaves = new Set(affected)
    for (const [w, slots] of this.timelines.entries()) {
      this.timelines[w] = slots.filter((slot) => slot.job === undefined || !leaves.has(slot.job))
    }
    // A job ranks above all that depends on it, so its own dependencies are always placed first.
    for (const id of affected.toSorted(this.byRank)) {
      const earliest = id === affected[0] ? now + COOL_DOWN : now
      this.placeInGap(this.jobs[id]!, earliest)
    }
    return affected
  }

  private withDependants(id: number): number[] {
    const found = [id]
    const seen = new Set(found)
    for (const job of found) {
      for (const successor of this.jobs[job]!.successors) {
        if (seen.has(successor)) continue
        seen.add(successor)
        found.push(successor)
      }
    }
    return found
  }

  private placeInGap({ id, duration, dependencies }: Job, notBefore: number): void {
    const earliest = dependencies.reduce((latest, d) => Math.max(latest, this.placements[d]!.end), notBefore)
    let best = { worker: 0, start: Infinity, at: 0 }
    for (const [worker, slots] of this.timelines.entries()) {
      let start = earliest
      let at = firstSlotEndingAfter(slots, earliest)
      while (at < slots.length && slots[at]!.start < start + duration) {
        start = slots[at]!.end
        at++
      }
      if (start < best.start) best = { worker, start, at }
    }
    const { worker, start, at } = best
    const end = start + duration
    this.timelines[worker]!.splice(at, 0, { start, end, job: id })
    this.placements[id] = { worker, start, end }
  }
}

function hashPlacements(hash: Hash, plan: Plan): void {
  for (const { worker, start } of plan.placements) {
    hash.add(worker)
    hash.add(start)
  }
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let graph = 0; graph < GRAPHS; graph++) {
    const jobs = drawJobs(rng)
    const ranks = rankJobs(jobs)
    const path = criticalPath(jobs, ranks)
    hash.add(ranks[path[0]!]!)
    for (const id of path) hash.add(id)

    const plan = new Plan(jobs, ranks)
    const firstLength = plan.length
    hash.add(firstLength)
    hashPlacements(hash, plan)
    let now = 0
    for (let failure = 0; failure < FAILURES; failure++) {
      now += 1 + rng.below(Math.floor(firstLength / FAILURES))
      const replanned = plan.fail(rng.below(WORKERS), now)
      hash.add(replanned.length)
      if (replanned.length === 0) continue
      hash.add(replanned[0]!)
      hash.add(plan.length)
    }
    hashPlacements(hash, plan)
  }
  return hash.value
})
