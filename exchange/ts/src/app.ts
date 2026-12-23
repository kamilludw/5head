import { signToken, verifyToken } from './auth.ts'
import { analyse, matchOrder, payouts } from './domain.ts'
import { type Holding, type Level, type Maker, type Outcome, type Trade, simulate } from './domain.ts'

export type Row = Record<string, unknown>
export interface Queryable {
  query(sql: string, params: unknown[]): Promise<Row[]>
}
export interface Db extends Queryable {
  /** Rolls back if `fn` throws. */
  tx<T>(fn: (tx: Queryable) => Promise<T>): Promise<T>
}

export type Input = {
  params: Record<string, string | undefined>
  query: URLSearchParams
  authorization: string | null
  body(): Promise<string>
}
export type Output = { status: number; json: unknown } | { status: number; csv: AsyncIterable<string> }
export type Route = { method: 'GET' | 'POST' | 'DELETE'; path: string; handle(input: Input): Promise<Output> }

export class ApiError extends Error {
  readonly status: number
  constructor(status: number, code: string) {
    super(code)
    this.status = status
  }
}

export const notFound = () => new ApiError(404, 'not_found')
const badRequest = () => new ApiError(400, 'bad_request')

type Market = {
  id: number
  slug: string
  question: string
  category: string
  status: string
  outcome: string | null
  lastPrice: number | null
  volume: number
}
type Order = {
  id: number
  marketId: number
  outcome: Outcome
  price: number
  qty: number
  remaining: number
  status: 'open' | 'filled' | 'cancelled'
}

const MARKET_COLUMNS = 'id, slug, question, category, status, outcome, last_price, volume'
const NEW_USER_BALANCE = 1_000_000

export function createRoutes(db: Db, secret: string): Route[] {
  function requireUser(input: Input): number {
    const userId = verifyToken(secret, input.authorization)
    if (userId === null) throw new ApiError(401, 'unauthorized')
    return userId
  }

  async function createUser(input: Input): Promise<Output> {
    const { name } = await jsonObject(input)
    if (typeof name !== 'string' || !/^[a-z0-9_-]{1,40}$/.test(name)) throw badRequest()
    const [user] = await db.query(
      'INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id',
      [name, NEW_USER_BALANCE],
    )
    if (user === undefined) throw new ApiError(409, 'name_taken')
    const id = Number(user.id)
    return { status: 201, json: { id, name, balance: NEW_USER_BALANCE, token: signToken(secret, id) } }
  }

  async function listMarkets(input: Input): Promise<Output> {
    const status = input.query.get('status')
    if (status !== null && status !== 'open' && status !== 'resolved') throw badRequest()
    const after = queryInt(input, 'after', 0, 0, 999_999_999)
    const limit = queryInt(input, 'limit', 20, 1, 100)
    const rows = await db.query(
      `SELECT ${MARKET_COLUMNS} FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4`,
      [after, status, input.query.get('category'), limit],
    )
    const markets = rows.map(toMarket)
    return { status: 200, json: { markets, next: markets.length === limit ? markets[limit - 1]!.id : null } }
  }

  async function getMarket(input: Input): Promise<Output> {
    const market = await findMarket(db, pathId(input))
    const levels = await db.query(
      "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC",
      [market.id],
    )
    const yes: Level[] = []
    const no: Level[] = []
    for (const row of levels) {
      const side = row.outcome === 'yes' ? yes : no
      if (side.length < 10) side.push({ price: Number(row.price), qty: Number(row.qty) })
    }
    return { status: 200, json: { ...market, book: { yes, no } } }
  }

  async function placeOrder(input: Input): Promise<Output> {
    const userId = requireUser(input)
    const marketId = pathId(input)
    const body = await jsonObject(input)
    const outcome = asOutcome(body.outcome)
    const price = asInt(body.price, 1, 99)
    const qty = asInt(body.qty, 1, 10_000)

    return db.tx(async (tx) => {
      await lockOpenMarket(tx, marketId)
      const [user] = await tx.query('SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE', [userId])
      if (user === undefined) throw new ApiError(401, 'unauthorized')
      if (price * qty > Number(user.balance)) throw new ApiError(422, 'insufficient_funds')

      // Every maker has at least 1 remaining, so `qty` makers always suffice.
      const makers = await tx.query(
        "SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5",
        [marketId, outcome === 'yes' ? 'no' : 'yes', 100 - price, userId, qty],
      )
      const { fills, remaining, spent } = matchOrder(price, qty, makers.map(toMaker))
      const status = remaining === 0 ? 'filled' : 'open'
      const [inserted] = await tx.query(
        'INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id',
        [marketId, userId, outcome, price, qty, remaining, status],
      )
      const order: Order = { id: Number(inserted!.id), marketId, outcome, price, qty, remaining, status }

      let tradeIds: number[] = []
      if (fills.length > 0) {
        const makerOrderIds = fills.map((f) => f.maker.orderId)
        const makerIds = fills.map((f) => f.maker.userId)
        const quantities = fills.map((f) => f.qty)
        const yesPrices = fills.map((f) => (outcome === 'yes' ? f.takerPrice : f.maker.price))
        await tx.query(
          "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id",
          [makerOrderIds, quantities],
        )
        const trades = await tx.query(
          'INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id',
          [marketId, order.id, userId, outcome, makerOrderIds, makerIds, yesPrices, quantities],
        )
        tradeIds = trades.map((row) => Number(row.id))
        const filled = qty - remaining
        await tx.query(
          "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty",
          [
            marketId,
            [...makerIds, userId],
            [...makerIds.map(() => (outcome === 'yes' ? 'no' : 'yes')), outcome],
            [...quantities, filled],
          ],
        )
        await tx.query('UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1', [
          marketId,
          yesPrices[yesPrices.length - 1],
          filled,
        ])
      }

      const balance = await credit(tx, userId, -spent)
      return {
        status: 201,
        json: {
          order,
          fills: fills.map((f, i) => ({ tradeId: tradeIds[i]!, price: f.takerPrice, qty: f.qty })),
          balance,
        },
      }
    })
  }

  async function cancelOrder(input: Input): Promise<Output> {
    const userId = requireUser(input)
    const orderId = pathId(input)
    return db.tx(async (tx) => {
      const [found] = await tx.query('SELECT market_id, user_id FROM orders WHERE id = $1', [orderId])
      if (found === undefined) throw notFound()
      if (Number(found.user_id) !== userId) throw new ApiError(403, 'forbidden')
      await tx.query('SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE', [Number(found.market_id)])
      const [row] = await tx.query(
        "UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status",
        [orderId],
      )
      if (row === undefined) throw new ApiError(409, 'order_not_open')
      const order = toOrder(row)
      return { status: 200, json: { order, balance: await credit(tx, userId, order.price * order.remaining) } }
    })
  }

  async function portfolio(input: Input): Promise<Output> {
    const userId = requireUser(input)
    const [user] = await db.query('SELECT balance FROM users WHERE id = $1', [userId])
    if (user === undefined) throw new ApiError(401, 'unauthorized')
    const positionRows = await db.query(
      'SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id',
      [userId],
    )
    const orderRows = await db.query(
      "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC",
      [userId],
    )
    const balance = Number(user.balance)
    let equity = balance
    const positions = positionRows.map((row) => {
      const yes = Number(row.yes_qty)
      const no = Number(row.no_qty)
      const last = Number(row.last_price ?? 50)
      const value = yes * last + no * (100 - last)
      equity += value
      return { marketId: Number(row.market_id), slug: String(row.slug), yes, no, value }
    })
    const openOrders = orderRows.map((row) => {
      const price = Number(row.price)
      const remaining = Number(row.remaining)
      equity += price * remaining
      return { id: Number(row.id), marketId: Number(row.market_id), outcome: String(row.outcome), price, remaining }
    })
    return { status: 200, json: { balance, equity, positions, openOrders } }
  }

  async function analytics(input: Input): Promise<Output> {
    const marketId = pathId(input)
    const bucket = queryInt(input, 'bucket', 3600, 1, 86_400)
    await findMarket(db, marketId)
    const rows = await db.query(
      'SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000',
      [marketId],
    )
    return { status: 200, json: analyse(rows.map(toTrade).reverse(), bucket) }
  }

  async function runSimulation(input: Input): Promise<Output> {
    const marketId = pathId(input)
    const body = await jsonObject(input)
    const paths = asInt(body.paths, 1, 100_000)
    const steps = asInt(body.steps, 1, 1000)
    const seed = asInt(body.seed, 0, 4_294_967_295)
    const market = await findMarket(db, marketId)
    return { status: 200, json: simulate(market.lastPrice ?? 50, paths, steps, seed) }
  }

  async function resolveMarket(input: Input): Promise<Output> {
    if (requireUser(input) !== 0) throw new ApiError(403, 'forbidden')
    const marketId = pathId(input)
    const outcome = asOutcome((await jsonObject(input)).outcome)
    return db.tx(async (tx) => {
      await lockOpenMarket(tx, marketId)
      const refunds = await tx.query(
        "UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount",
        [marketId],
      )
      const positions = await tx.query('DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty', [
        marketId,
      ])
      const owed = payouts([
        ...refunds.map((row) => ({ userId: Number(row.user_id), amount: Number(row.amount) })),
        ...positions.map((row) => ({
          userId: Number(row.user_id),
          amount: 100 * Number(outcome === 'yes' ? row.yes_qty : row.no_qty),
        })),
      ])
      const userIds = owed.map((o) => o.userId)
      await tx.query('SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE', [userIds])
      await tx.query(
        'UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id',
        [userIds, owed.map((o) => o.amount)],
      )
      const [row] = await tx.query(
        `UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING ${MARKET_COLUMNS}`,
        [marketId, outcome],
      )
      const paidTotal = owed.reduce((sum: number, o: Holding) => sum + o.amount, 0)
      return { status: 200, json: { market: toMarket(row!), paidUsers: owed.length, paidTotal } }
    })
  }

  async function exportTrades(input: Input): Promise<Output> {
    const market = await findMarket(db, pathId(input))
    return { status: 200, csv: tradesCsv(db, market.id) }
  }

  return [
    { method: 'GET', path: '/healthz', handle: async () => ({ status: 200, json: { ok: true } }) },
    { method: 'POST', path: '/users', handle: createUser },
    { method: 'GET', path: '/markets', handle: listMarkets },
    { method: 'GET', path: '/markets/:id', handle: getMarket },
    { method: 'POST', path: '/markets/:id/orders', handle: placeOrder },
    { method: 'DELETE', path: '/orders/:id', handle: cancelOrder },
    { method: 'GET', path: '/me/portfolio', handle: portfolio },
    { method: 'GET', path: '/markets/:id/analytics', handle: analytics },
    { method: 'POST', path: '/markets/:id/simulate', handle: runSimulation },
    { method: 'POST', path: '/markets/:id/resolve', handle: resolveMarket },
    { method: 'GET', path: '/markets/:id/trades.csv', handle: exportTrades },
  ]
}

export function errorOutput(error: unknown): { status: number; json: unknown } {
  if (error instanceof ApiError) return { status: error.status, json: { error: error.message } }
  console.error(error)
  return { status: 500, json: { error: 'internal' } }
}

async function findMarket(q: Queryable, id: number): Promise<Market> {
  const [row] = await q.query(`SELECT ${MARKET_COLUMNS} FROM markets WHERE id = $1`, [id])
  if (row === undefined) throw notFound()
  return toMarket(row)
}

async function lockOpenMarket(tx: Queryable, id: number): Promise<void> {
  const [market] = await tx.query('SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE', [id])
  if (market === undefined) throw notFound()
  if (market.status !== 'open') throw new ApiError(409, 'market_closed')
}

async function credit(tx: Queryable, userId: number, amount: number): Promise<number> {
  const [user] = await tx.query('UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance', [userId, amount])
  return Number(user!.balance)
}

async function* tradesCsv(db: Db, marketId: number): AsyncGenerator<string> {
  yield 'id,yes_price,qty,maker_id,taker_id,ts\n'
  let after = 0
  while (true) {
    const rows = await db.query(
      'SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000',
      [marketId, after],
    )
    let chunk = ''
    for (const row of rows) chunk += `${row.id},${row.yes_price},${row.qty},${row.maker_id},${row.taker_id},${row.t}\n`
    if (chunk !== '') yield chunk
    if (rows.length < 1000) return
    after = Number(rows[rows.length - 1]!.id)
  }
}

async function jsonObject(input: Input): Promise<Record<string, unknown>> {
  let value: unknown
  try {
    value = JSON.parse(await input.body())
  } catch {
    throw badRequest()
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) throw badRequest()
  return value as Record<string, unknown>
}

function asInt(value: unknown, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) throw badRequest()
  return value
}

function asOutcome(value: unknown): Outcome {
  if (value !== 'yes' && value !== 'no') throw badRequest()
  return value
}

function pathId(input: Input): number {
  const raw = input.params.id ?? ''
  if (!/^[1-9][0-9]{0,8}$/.test(raw)) throw notFound()
  return Number(raw)
}

function queryInt(input: Input, name: string, fallback: number, min: number, max: number): number {
  const raw = input.query.get(name)
  if (raw === null) return fallback
  if (!/^[0-9]{1,9}$/.test(raw)) throw badRequest()
  return asInt(Number(raw), min, max)
}

function toMarket(row: Row): Market {
  return {
    id: Number(row.id),
    slug: String(row.slug),
    question: String(row.question),
    category: String(row.category),
    status: String(row.status),
    outcome: row.outcome === null ? null : String(row.outcome),
    lastPrice: row.last_price === null ? null : Number(row.last_price),
    volume: Number(row.volume),
  }
}

function toOrder(row: Row): Order {
  return {
    id: Number(row.id),
    marketId: Number(row.market_id),
    outcome: row.outcome as Outcome,
    price: Number(row.price),
    qty: Number(row.qty),
    remaining: Number(row.remaining),
    status: row.status as Order['status'],
  }
}

function toMaker(row: Row): Maker {
  return { orderId: Number(row.id), userId: Number(row.user_id), price: Number(row.price), remaining: Number(row.remaining) }
}

function toTrade(row: Row): Trade {
  return {
    yesPrice: Number(row.yes_price),
    qty: Number(row.qty),
    makerId: Number(row.maker_id),
    takerId: Number(row.taker_id),
    takerOutcome: row.taker_outcome as Outcome,
    t: Number(row.t),
  }
}
