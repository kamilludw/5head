import type { BunRequest, TransactionSQL } from 'bun'
import { type Maker, type Outcome, matchOrder } from '../ts/src/domain.ts'
import { createToken, requireUser, unauthorized } from './auth.ts'
import { lockOpenMarket, sql } from './db.ts'
import { ApiError, asInt, asOutcome, badRequest, jsonObject, notFound, pathId } from './http.ts'

type Order = {
  id: number
  marketId: number
  outcome: Outcome
  price: number
  qty: number
  remaining: number
  status: 'open' | 'filled' | 'cancelled'
}

const NEW_USER_BALANCE = 1_000_000

export async function createUser(req: Request): Promise<Response> {
  const { name } = await jsonObject(req)
  if (typeof name !== 'string' || !/^[a-z0-9_-]{1,40}$/.test(name)) throw badRequest()
  const [user] = await sql<{ id: number }[]>`INSERT INTO users (name, balance) VALUES (${name}, ${NEW_USER_BALANCE}) ON CONFLICT (name) DO NOTHING RETURNING id`
  if (user === undefined) throw new ApiError(409, 'name_taken')
  return Response.json({ id: user.id, name, balance: NEW_USER_BALANCE, token: createToken(user.id) }, { status: 201 })
}

export async function placeOrder(req: BunRequest<'/markets/:id/orders'>): Promise<Response> {
  const userId = requireUser(req)
  const marketId = pathId(req.params.id)
  const body = await jsonObject(req)
  const outcome = asOutcome(body.outcome)
  const price = asInt(body.price, 1, 99)
  const qty = asInt(body.qty, 1, 10_000)
  const opposite = outcome === 'yes' ? 'no' : 'yes'

  const placed = await sql.begin(async (tx) => {
    await lockOpenMarket(tx, marketId)
    const [user] = await tx<{ balance: string }[]>`SELECT balance FROM users WHERE id = ${userId} FOR NO KEY UPDATE`
    if (user === undefined) throw unauthorized()
    if (price * qty > Number(user.balance)) throw new ApiError(422, 'insufficient_funds')

    // Every maker has at least 1 remaining, so `qty` makers always suffice.
    const crossing = await tx<{ id: number; userId: number; price: number; remaining: number }[]>`SELECT id, user_id, price, remaining FROM orders WHERE market_id = ${marketId} AND outcome = ${opposite} AND status = 'open' AND price >= ${100 - price} AND user_id <> ${userId} ORDER BY price DESC, id LIMIT ${qty}`
    const makers: Maker[] = crossing.map(({ id, ...maker }) => ({ orderId: id, ...maker }))
    const { fills, remaining, spent } = matchOrder(price, qty, makers)
    const status = remaining === 0 ? 'filled' : 'open'
    const [inserted] = await tx<{ id: number }[]>`INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES (${marketId}, ${userId}, ${outcome}, ${price}, ${qty}, ${remaining}, ${status}) RETURNING id`
    const order: Order = { id: inserted!.id, marketId, outcome, price, qty, remaining, status }

    let trades: { id: number }[] = []
    if (fills.length > 0) {
      const makerOrderIds = fills.map((f) => f.maker.orderId)
      const makerIds = fills.map((f) => f.maker.userId)
      const quantities = fills.map((f) => f.qty)
      const yesPrices = fills.map((f) => (outcome === 'yes' ? f.takerPrice : f.maker.price))
      const filled = qty - remaining
      await tx`UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest(${makerOrderIds}::int[], ${quantities}::int[]) AS f(id, qty) WHERE o.id = f.id`
      trades = await tx<{ id: number }[]>`INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT ${marketId}, f.maker_order_id, ${order.id}, f.maker_id, ${userId}, ${outcome}, f.yes_price, f.qty FROM unnest(${makerOrderIds}::int[], ${makerIds}::int[], ${yesPrices}::int[], ${quantities}::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id`
      const holders = [...makerIds, userId]
      const outcomes = [...makerIds.map(() => opposite), outcome]
      await tx`INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, ${marketId}, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest(${holders}::int[], ${outcomes}::text[], ${[...quantities, filled]}::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty`
      // Not a template: that numbers its parameters in order of appearance, and the text must be the other runtimes'.
      await tx.unsafe('UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1', [
        marketId,
        yesPrices.at(-1),
        filled,
      ])
    }

    const balance = await credit(tx, userId, -spent)
    return { order, fills: fills.map((f, i) => ({ tradeId: trades[i]!.id, price: f.takerPrice, qty: f.qty })), balance }
  })
  return Response.json(placed, { status: 201 })
}

export async function cancelOrder(req: BunRequest<'/orders/:id'>): Promise<Response> {
  const userId = requireUser(req)
  const orderId = pathId(req.params.id)
  const cancelled = await sql.begin(async (tx) => {
    const [found] = await tx<{ marketId: number; userId: number }[]>`SELECT market_id, user_id FROM orders WHERE id = ${orderId}`
    if (found === undefined) throw notFound()
    if (found.userId !== userId) throw new ApiError(403, 'forbidden')
    await tx`SELECT status FROM markets WHERE id = ${found.marketId} FOR NO KEY UPDATE`
    const [order] = await tx<Order[]>`UPDATE orders SET status = 'cancelled' WHERE id = ${orderId} AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status`
    if (order === undefined) throw new ApiError(409, 'order_not_open')
    return { order, balance: await credit(tx, userId, order.price * order.remaining) }
  })
  return Response.json(cancelled)
}

export async function portfolio(req: Request): Promise<Response> {
  const userId = requireUser(req)
  const [user] = await sql<{ balance: string }[]>`SELECT balance FROM users WHERE id = ${userId}`
  if (user === undefined) throw unauthorized()
  const held = await sql<{ marketId: number; slug: string; yesQty: string; noQty: string; lastPrice: number | null }[]>`SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = ${userId} ORDER BY p.market_id`
  const openOrders = await sql<Omit<Order, 'qty' | 'status'>[]>`SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = ${userId} AND status = 'open' ORDER BY id DESC`

  const balance = Number(user.balance)
  let equity = balance
  const positions = held.map(({ marketId, slug, yesQty, noQty, lastPrice }) => {
    const yes = Number(yesQty)
    const no = Number(noQty)
    const last = lastPrice ?? 50
    const value = yes * last + no * (100 - last)
    equity += value
    return { marketId, slug, yes, no, value }
  })
  for (const { price, remaining } of openOrders) equity += price * remaining
  return Response.json({ balance, equity, positions, openOrders })
}

async function credit(tx: TransactionSQL, userId: number, amount: number): Promise<number> {
  // Not a template, for the same reason as in `placeOrder`.
  const [user] = await tx.unsafe<{ balance: string }[]>(
    'UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance',
    [userId, amount],
  )
  return Number(user!.balance)
}
