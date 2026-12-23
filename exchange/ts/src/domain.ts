// Pure rules of the market. No I/O; see spec/SPEC.md.

export type Outcome = 'yes' | 'no'

export type Maker = { orderId: number; userId: number; price: number; remaining: number }
export type Fill = { maker: Maker; qty: number; takerPrice: number }
export type Match = { fills: Fill[]; remaining: number; spent: number }

/** `makers` must be the crossing orders, best first. */
export function matchOrder(price: number, qty: number, makers: Maker[]): Match {
  const fills: Fill[] = []
  let remaining = qty
  let spent = 0
  for (const maker of makers) {
    if (remaining === 0) break
    const filled = Math.min(remaining, maker.remaining)
    const takerPrice = 100 - maker.price
    fills.push({ maker, qty: filled, takerPrice })
    remaining -= filled
    spent += filled * takerPrice
  }
  return { fills, remaining, spent: spent + remaining * price }
}

export type Level = { price: number; qty: number }

export type Trade = { yesPrice: number; qty: number; makerId: number; takerId: number; takerOutcome: Outcome; t: number }
export type Candle = { t: number; o: number; h: number; l: number; c: number; v: number }
export type Trader = { userId: number; volume: number; pnl: number }
export type Analytics = {
  trades: number
  lastPrice: number | null
  vwapMilli: number
  candles: Candle[]
  topTraders: Trader[]
}

/** `trades` must be oldest first. */
export function analyse(trades: Trade[], bucket: number): Analytics {
  const candles: Candle[] = []
  const traders = new Map<number, Trader>()
  const last = trades.length > 0 ? trades[trades.length - 1]!.yesPrice : null
  let candle: Candle | null = null
  let notional = 0
  let volume = 0

  for (const trade of trades) {
    const p = trade.yesPrice
    const t = trade.t - (trade.t % bucket)
    if (candle === null || candle.t !== t) {
      candle = { t, o: p, h: p, l: p, c: p, v: 0 }
      candles.push(candle)
    }
    candle.h = Math.max(candle.h, p)
    candle.l = Math.min(candle.l, p)
    candle.c = p
    candle.v += trade.qty
    notional += p * trade.qty
    volume += trade.qty

    const takerPnl = (trade.takerOutcome === 'yes' ? last! - p : p - last!) * trade.qty
    addTrade(traders, trade.takerId, trade.qty, takerPnl)
    addTrade(traders, trade.makerId, trade.qty, -takerPnl)
  }

  const topTraders = [...traders.values()].sort((a, b) => b.volume - a.volume || a.userId - b.userId).slice(0, 10)
  const vwapMilli = volume === 0 ? 0 : Math.floor((1000 * notional) / volume)
  return { trades: trades.length, lastPrice: last, vwapMilli, candles, topTraders }
}

function addTrade(traders: Map<number, Trader>, userId: number, qty: number, pnl: number): void {
  const trader = traders.get(userId)
  if (trader === undefined) {
    traders.set(userId, { userId, volume: qty, pnl })
    return
  }
  trader.volume += qty
  trader.pnl += pnl
}

export type Simulation = {
  paths: number
  steps: number
  yes: number
  no: number
  undecided: number
  meanMilli: number
  percentiles: number[]
}

export function simulate(start: number, paths: number, steps: number, seed: number): Simulation {
  const histogram = new Array<number>(101).fill(0)
  let s = (seed ^ 0x9e3779b9) | 0
  if (s === 0) s = 1
  let yes = 0
  let no = 0

  for (let path = 0; path < paths; path++) {
    let p = start
    let bucket = -1
    for (let step = 0; step < steps; step++) {
      s ^= s << 13
      s ^= s >>> 17
      s ^= s << 5
      p = p + ((s >>> 0) / 4294967296 - 0.5) * 8
      if (p <= 0) {
        no++
        bucket = 0
        break
      }
      if (p >= 100) {
        yes++
        bucket = 100
        break
      }
    }
    if (bucket === -1) bucket = Math.floor(p)
    histogram[bucket]! += 1
  }

  let sum = 0
  for (let i = 0; i <= 100; i++) sum += i * histogram[i]!
  const percentiles = [5, 25, 50, 75, 95].map((q) => percentile(histogram, Math.ceil((paths * q) / 100)))
  return { paths, steps, yes, no, undecided: paths - yes - no, meanMilli: Math.floor((1000 * sum) / paths), percentiles }
}

function percentile(histogram: number[], rank: number): number {
  let seen = 0
  for (let i = 0; i < histogram.length; i++) {
    seen += histogram[i]!
    if (seen >= rank) return i
  }
  return 100
}

export type Holding = { userId: number; amount: number }

/** Sums what each user is owed, by user id ascending, leaving out users owed nothing. */
export function payouts(holdings: Holding[]): Holding[] {
  const owed = new Map<number, number>()
  for (const { userId, amount } of holdings) owed.set(userId, (owed.get(userId) ?? 0) + amount)
  const result: Holding[] = []
  for (const [userId, amount] of owed) if (amount > 0) result.push({ userId, amount })
  return result.sort((a, b) => a.userId - b.userId)
}
