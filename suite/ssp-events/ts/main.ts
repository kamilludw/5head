import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const BIDS = 240_000
const NOTICES_PER_ITERATION = 200_000
const CAMPAIGNS = 40
const REASONS = 4
const SECONDS = [10, 15, 20, 30]

const MINUTE = 60_000
const DEDUPE_MS = 10 * MINUTE
const JOIN_MS = 15 * MINUTE

type Common = { id: string; bid: string; campaign: number; at: number; arrivedAt: number }
type Win = Common & { kind: 'win'; priceCents: number }
type Loss = Common & { kind: 'loss'; reason: number }
type Play = Common & { kind: 'play'; seconds: number }
type Notice = Win | Loss | Play

type Sums = {
  wins: number
  spendCents: number
  /** By reason. */
  losses: number[]
  plays: number
  seconds: number
  pairs: number
  pairedCents: number
  /** From win to play, summed over the pairs. */
  delayMs: number
}

/** First in, first out. */
class Queue<T> {
  private items: T[] = []
  private head = 0

  get first(): T | undefined {
    return this.items[this.head]
  }

  push(item: T): void {
    this.items.push(item)
  }

  dropFirst(): void {
    this.head++
    if (this.head < 1024 || this.head * 2 < this.items.length) return
    this.items = this.items.slice(this.head)
    this.head = 0
  }
}

// --- The pipeline

class Pipeline {
  private readonly hash: Hash
  private readonly lateness: number

  private readonly known = new Set<string>()
  private readonly knownByArrival = new Queue<Notice>()
  /** By bid: the half of a pair that came first. */
  private readonly waiting = new Map<string, Win | Play>()
  private readonly waitingByArrival = new Queue<Win | Play>()

  private readonly windows = new Map<number, Map<number, Sums>>()
  /** The minutes before this one are closed. */
  private firstOpen = 0

  private duplicates = 0
  private late = 0
  private readonly unplayed = Array.from({ length: CAMPAIGNS }, () => 0)
  private readonly orphaned = Array.from({ length: CAMPAIGNS }, () => 0)

  constructor(hash: Hash, lateness: number) {
    this.hash = hash
    this.lateness = lateness
  }

  process(notice: Notice): void {
    this.forgetIds(notice.arrivedAt - DEDUPE_MS)
    this.giveUp(notice.arrivedAt - JOIN_MS)
    if (this.known.has(notice.id)) {
      this.duplicates++
      return
    }
    this.known.add(notice.id)
    this.knownByArrival.push(notice)

    const minute = Math.floor(notice.at / MINUTE)
    if (minute < this.firstOpen) {
      this.late++
      return
    }
    this.count(notice, this.sumsOf(minute, notice.campaign))
    this.closeBefore(Math.floor((notice.at - this.lateness) / MINUTE))
  }

  finish(): void {
    this.closeBefore(Infinity)
    for (const n of [this.duplicates, this.late, this.known.size, this.waiting.size]) this.hash.add(n)
    for (let campaign = 0; campaign < CAMPAIGNS; campaign++) {
      this.hash.add(this.unplayed[campaign]!)
      this.hash.add(this.orphaned[campaign]!)
    }
  }

  private forgetIds(until: number): void {
    for (let first = this.knownByArrival.first; first !== undefined && first.arrivedAt <= until; first = this.knownByArrival.first) {
      this.known.delete(first.id)
      this.knownByArrival.dropFirst()
    }
  }

  private giveUp(until: number): void {
    for (let first = this.waitingByArrival.first; first !== undefined && first.arrivedAt <= until; first = this.waitingByArrival.first) {
      this.waitingByArrival.dropFirst()
      // It may have found its other half since.
      if (this.waiting.get(first.bid) !== first) continue
      this.waiting.delete(first.bid)
      if (first.kind === 'win') this.unplayed[first.campaign]!++
      else this.orphaned[first.campaign]!++
    }
  }

  private sumsOf(minute: number, campaign: number): Sums {
    let window = this.windows.get(minute)
    if (window === undefined) {
      window = new Map()
      this.windows.set(minute, window)
    }
    let sums = window.get(campaign)
    if (sums === undefined) {
      const losses = Array.from({ length: REASONS }, () => 0)
      sums = { wins: 0, spendCents: 0, losses, plays: 0, seconds: 0, pairs: 0, pairedCents: 0, delayMs: 0 }
      window.set(campaign, sums)
    }
    return sums
  }

  private count(notice: Notice, sums: Sums): void {
    switch (notice.kind) {
      case 'win':
        sums.wins++
        sums.spendCents += notice.priceCents
        this.join(notice, sums)
        break
      case 'loss':
        sums.losses[notice.reason]!++
        break
      case 'play':
        sums.plays++
        sums.seconds += notice.seconds
        this.join(notice, sums)
        break
    }
  }

  private join(notice: Win | Play, sums: Sums): void {
    const other = this.waiting.get(notice.bid)
    if (other?.kind === 'win' && notice.kind === 'play') this.pair(other, notice, sums)
    else if (other?.kind === 'play' && notice.kind === 'win') this.pair(notice, other, sums)
    else {
      this.waiting.set(notice.bid, notice)
      this.waitingByArrival.push(notice)
    }
  }

  private pair(win: Win, play: Play, sums: Sums): void {
    this.waiting.delete(win.bid)
    sums.pairs++
    sums.pairedCents += win.priceCents
    sums.delayMs += play.at - win.at
  }

  private closeBefore(minute: number): void {
    if (minute <= this.firstOpen) return
    this.firstOpen = minute
    const due = [...this.windows].filter(([m]) => m < minute).sort(([a], [b]) => a - b)
    for (const [m, window] of due) {
      this.windows.delete(m)
      this.hashWindow(m, window)
    }
  }

  private hashWindow(minute: number, window: Map<number, Sums>): void {
    const { hash } = this
    hash.add(minute)
    hash.add(window.size)
    for (const [campaign, s] of [...window].sort(([a], [b]) => a - b)) {
      hash.add(campaign)
      hash.add(s.wins)
      hash.add(s.spendCents)
      for (const count of s.losses) hash.add(count)
      hash.add(s.plays)
      hash.add(s.seconds)
      hash.add(s.pairs)
      hash.add(s.pairedCents)
      hash.add(s.delayMs)
    }
  }
}

// --- The stream

function drawDelay(rng: Rng): number {
  const kind = rng.below(100)
  if (kind < 80) return rng.below(2000)
  return rng.below(kind < 97 ? 60_000 : 900_000)
}

function makeStream(): Notice[] {
  const rng = new Rng(63)
  const stream: Notice[] = []
  const send = (notice: Notice) => {
    notice.arrivedAt = notice.at + drawDelay(rng)
    stream.push(notice)
    if (rng.below(20) !== 0) return
    const pause = rng.below(rng.below(10) === 0 ? 1_200_000 : 60_000)
    stream.push({ ...notice, arrivedAt: notice.arrivedAt + pause })
  }

  let at = 0
  for (let b = 0; b < BIDS; b++) {
    at += rng.below(60)
    const u = rng.float()
    const campaign = Math.floor(u * u * CAMPAIGNS)
    const bid = (Math.imul(b, 0x9e3779b1) >>> 0).toString(16).padStart(8, '0')
    const wins = rng.below(100) < 35
    let plays: boolean
    if (wins) {
      const priceCents = 100 + rng.below(900)
      send({ kind: 'win', id: `${bid}-win`, bid, campaign, at, arrivedAt: 0, priceCents })
      plays = rng.below(10) !== 0
    } else {
      send({ kind: 'loss', id: `${bid}-loss`, bid, campaign, at, arrivedAt: 0, reason: rng.below(REASONS) })
      plays = rng.below(200) === 0
    }
    if (!plays) continue
    const playedAt = at + 1000 + rng.below(240_000)
    const seconds = SECONDS[rng.below(SECONDS.length)]!
    send({ kind: 'play', id: `${bid}-play`, bid, campaign, at: playedAt, arrivedAt: 0, seconds })
  }
  // Sorting is stable, so notices that arrive together keep their order.
  return stream.sort((a, b) => a.arrivedAt - b.arrivedAt)
}

const stream = makeStream()

run((i) => {
  const rng = new Rng(i)
  const first = rng.below(stream.length - NOTICES_PER_ITERATION)
  const hash = new Hash()
  const pipeline = new Pipeline(hash, 30_000 + rng.below(90_000))
  for (const notice of stream.slice(first, first + NOTICES_PER_ITERATION)) pipeline.process(notice)
  pipeline.finish()
  return hash.value
})
