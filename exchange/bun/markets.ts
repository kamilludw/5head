import type { BunRequest } from 'bun'
import { type Level, type Outcome, type Trade, analyse, payouts, simulate } from '../ts/src/domain.ts'
import { requireUser } from './auth.ts'
import { lockOpenMarket, sql } from './db.ts'
import { ApiError, asInt, asOutcome, badRequest, jsonObject, notFound, pathId, queryInt } from './http.ts'

type Market = {
  id: number
  slug: string
  question: string
  category: string
  status: string
  outcome: Outcome | null
  lastPrice: number | null
  volume: number
}
type MarketRow = Omit<Market, 'volume'> & { volume: string }

const MARKET_COLUMNS = 'id, slug, question, category, status, outcome, last_price, volume'
const toMarket = (row: MarketRow): Market => ({ ...row, volume: Number(row.volume) })

export async function listMarkets(req: Request): Promise<Response> {
  const query = new URL(req.url).searchParams
  const status = query.get('status')
  if (status !== null && status !== 'open' && status !== 'resolved') throw badRequest()
  const after = queryInt(query.get('after'), 0, 0, 999_999_999)
  const limit = queryInt(query.get('limit'), 20, 1, 100)
  // `$2` and `$3` repeat a parameter: interpolating the value again would add another one.
  const rows = await sql<MarketRow[]>`SELECT ${sql.unsafe(MARKET_COLUMNS)} FROM markets WHERE id > ${after} AND (${status}::text IS NULL OR status = $2) AND (${query.get('category')}::text IS NULL OR category = $3) ORDER BY id LIMIT ${limit}`
  const markets = rows.map(toMarket)
  return Response.json({ markets, next: markets.length === limit ? markets.at(-1)!.id : null })
}

export async function getMarket(req: BunRequest<'/markets/:id'>): Promise<Response> {
  const market = await findMarket(pathId(req.params.id))
  const levels = await sql<(Level & { outcome: Outcome })[]>`SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = ${market.id} AND status = 'open' GROUP BY outcome, price ORDER BY price DESC`
  const book: Record<Outcome, Level[]> = { yes: [], no: [] }
  for (const { outcome, price, qty } of levels) {
    if (book[outcome].length < 10) book[outcome].push({ price, qty })
  }
  return Response.json({ ...market, book })
}

export async function analytics(req: BunRequest<'/markets/:id/analytics'>): Promise<Response> {
  const marketId = pathId(req.params.id)
  const bucket = queryInt(new URL(req.url).searchParams.get('bucket'), 3600, 1, 86_400)
  await findMarket(marketId)
  const trades = await sql<Trade[]>`SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = ${marketId} ORDER BY id DESC LIMIT 2000`
  return Response.json(analyse(trades.reverse(), bucket))
}

export async function runSimulation(req: BunRequest<'/markets/:id/simulate'>): Promise<Response> {
  const marketId = pathId(req.params.id)
  const body = await jsonObject(req)
  const paths = asInt(body.paths, 1, 100_000)
  const steps = asInt(body.steps, 1, 1000)
  const seed = asInt(body.seed, 0, 4_294_967_295)
  const market = await findMarket(marketId)
  return Response.json(simulate(market.lastPrice ?? 50, paths, steps, seed))
}

export async function resolveMarket(req: BunRequest<'/markets/:id/resolve'>): Promise<Response> {
  if (requireUser(req) !== 0) throw new ApiError(403, 'forbidden')
  const marketId = pathId(req.params.id)
  const outcome = asOutcome((await jsonObject(req)).outcome)
  const resolved = await sql.begin(async (tx) => {
    await lockOpenMarket(tx, marketId)
    const refunds = await tx<{ userId: number; amount: number }[]>`UPDATE orders SET status = 'cancelled' WHERE market_id = ${marketId} AND status = 'open' RETURNING user_id, price * remaining AS amount`
    const positions = await tx<{ userId: number; yesQty: string; noQty: string }[]>`DELETE FROM positions WHERE market_id = ${marketId} RETURNING user_id, yes_qty, no_qty`
    const winnings = positions.map(({ userId, yesQty, noQty }) => ({
      userId,
      amount: 100 * Number(outcome === 'yes' ? yesQty : noQty),
    }))
    const owed = payouts([...refunds, ...winnings])
    const userIds = owed.map((o) => o.userId)
    const amounts = owed.map((o) => o.amount)
    await tx`SELECT id FROM users WHERE id = ANY(${userIds}::int[]) ORDER BY id FOR NO KEY UPDATE`
    await tx`UPDATE users u SET balance = u.balance + o.amount FROM unnest(${userIds}::int[], ${amounts}::bigint[]) AS o(id, amount) WHERE u.id = o.id`
    // Not a template: that numbers its parameters in order of appearance, and the text must be the other runtimes'.
    const [market] = await tx.unsafe<MarketRow[]>(
      `UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING ${MARKET_COLUMNS}`,
      [marketId, outcome],
    )
    const paidTotal = amounts.reduce((sum, amount) => sum + amount, 0)
    return { market: toMarket(market!), paidUsers: owed.length, paidTotal }
  })
  return Response.json(resolved)
}

export async function exportTrades(req: BunRequest<'/markets/:id/trades.csv'>): Promise<Response> {
  const market = await findMarket(pathId(req.params.id))
  return new Response(tradesCsv(market.id), { headers: { 'content-type': 'text/csv' } })
}

async function* tradesCsv(marketId: number): AsyncGenerator<string> {
  yield 'id,yes_price,qty,maker_id,taker_id,ts\n'
  let after = 0
  while (true) {
    const rows = await sql<number[][]>`SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = ${marketId} AND id > ${after} ORDER BY id LIMIT 1000`.values()
    let chunk = ''
    for (const row of rows) chunk += `${row.join()}\n`
    if (chunk !== '') yield chunk
    if (rows.length < 1000) return
    after = rows.at(-1)![0]!
  }
}

async function findMarket(id: number): Promise<Market> {
  const [row] = await sql<MarketRow[]>`SELECT ${sql.unsafe(MARKET_COLUMNS)} FROM markets WHERE id = ${id}`
  if (row === undefined) throw notFound()
  return toMarket(row)
}
