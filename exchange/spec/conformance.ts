// Sends one request sequence to every variant and requires byte-identical answers, golden values where
// the right answer is known, and conserved money. Usage: bun conformance.ts name=http://host:port=db ...
import { SQL } from 'bun'
import { createHmac } from 'node:crypto'

const SECRET = process.env.AUTH_SECRET ?? 'secret'
const PG = process.env.PG_URL ?? 'postgres://postgres:5head@5head-db:5432'

type Target = { name: string; url: string; db: SQL }
const targets: Target[] = process.argv.slice(2).map((arg) => {
  const [name, url, db] = arg.split('=')
  if (name === undefined || url === undefined || db === undefined) throw new Error(`bad target ${arg}`)
  return { name, url, db: new SQL(`${PG}/${db}`, { max: 2 }) }
})

const NEW_USERS = 2 // alice and bob
let checks = 0
let failures = 0
function check(ok: boolean, message: string): void {
  checks++
  if (ok) return
  failures++
  console.error(`FAIL ${message}`)
}

const token = (userId: number) => `${userId}.${createHmac('sha256', SECRET).update(String(userId)).digest('hex')}`

type Call = { method?: string; path: string; as?: number; body?: unknown; raw?: string; authorization?: string }
type Reply = { status: number; type: string; body: string }

async function call(target: Target, c: Call): Promise<Reply> {
  const headers: Record<string, string> = {}
  if (c.as !== undefined) headers.authorization = `Bearer ${token(c.as)}`
  if (c.authorization !== undefined) headers.authorization = c.authorization
  const body = c.raw ?? (c.body === undefined ? undefined : JSON.stringify(c.body))
  if (body !== undefined) headers['content-type'] = 'application/json'
  const res = await fetch(target.url + c.path, { method: c.method ?? 'GET', headers, ...(body === undefined ? {} : { body }) })
  return { status: res.status, type: res.headers.get('content-type') ?? '', body: await res.text() }
}

/** Every variant must give the same reply; returns it. */
async function same(c: Call, status: number, expected?: unknown): Promise<any> {
  const label = `${c.method ?? 'GET'} ${c.path} ${c.raw ?? JSON.stringify(c.body) ?? ''}`
  const replies = await Promise.all(targets.map((t) => call(t, c)))
  const first = replies[0]!
  replies.forEach((reply, i) => {
    const name = targets[i]!.name
    check(reply.status === status, `${name}: ${label}: status ${reply.status}, want ${status}: ${reply.body.slice(0, 200)}`)
    check(reply.body === first.body, `${name}: ${label}: differs from ${targets[0]!.name}\n  ${reply.body.slice(0, 300)}\n  ${first.body.slice(0, 300)}`)
    check(reply.type.startsWith(first.type.split(';')[0]!), `${name}: ${label}: content-type ${reply.type}`)
  })
  if (expected !== undefined) {
    check(first.body === JSON.stringify(expected), `${label}: got ${first.body.slice(0, 400)}\n  want ${JSON.stringify(expected)}`)
  }
  return first.type.startsWith('application/json') ? JSON.parse(first.body) : first.body
}

const error = (code: string) => ({ error: code })

async function reads(): Promise<void> {
  await same({ path: '/healthz' }, 200, { ok: true })
  await same({ path: '/nope' }, 404, error('not_found'))
  await same({ method: 'DELETE', path: '/healthz' }, 404, error('not_found'))

  const page = await same({ path: '/markets' }, 200)
  check(page.markets.length === 20 && page.next === 20, 'default page is 20 markets')
  check(page.markets[0].question.includes('"1"') && page.markets[0].question.includes('é'), 'text survives the trip')
  const lastPage = await same({ path: '/markets?after=150&limit=100' }, 200)
  check(lastPage.markets.length === 50 && lastPage.next === null, 'a short page has no next')
  const filtered = await same({ path: '/markets?status=open&category=sport&limit=100' }, 200)
  check(filtered.markets.length === 40, 'category filter')
  await same({ path: '/markets?category=caf%C3%A9+x' }, 200, { markets: [], next: null })
  for (const q of ['limit=0', 'limit=101', 'limit=x', 'limit=', 'after=-1', 'status=shut']) {
    await same({ path: `/markets?${q}` }, 400, error('bad_request'))
  }

  const market = await same({ path: '/markets/1' }, 200)
  check(market.book.yes.length === 10 && market.book.no.length === 10, 'ten levels a side')
  check(market.book.yes[0].price === 48, 'best level first')
  await same({ path: '/markets/200' }, 200)
  for (const id of ['0', '01', '201', 'abc', '1.5', '-1', '9999999999']) await same({ path: `/markets/${id}` }, 404, error('not_found'))

  for (const q of ['', '?bucket=60', '?bucket=86400', '?bucket=7']) {
    const a = await same({ path: `/markets/7/analytics${q}` }, 200)
    check(a.trades === 2000 && a.topTraders.length === 10, 'analytics cover 2000 trades')
    check(a.candles.every((c: any) => c.l <= c.o && c.o <= c.h && c.l <= c.c && c.c <= c.h), 'candles are ordered')
  }
  await same({ path: '/markets/100/analytics' }, 200, { trades: 0, lastPrice: null, vwapMilli: 0, candles: [], topTraders: [] })
  await same({ path: '/markets/7/analytics?bucket=0' }, 400, error('bad_request'))
  await same({ path: '/markets/999/analytics' }, 404, error('not_found'))

  const csv: string = await same({ path: '/markets/3/trades.csv' }, 200)
  check(csv.split('\n').length === 2002 && csv.startsWith('id,yes_price,'), 'csv has 2000 rows and a header')
  await same({ path: '/markets/100/trades.csv' }, 200, undefined)
  await same({ path: '/markets/999/trades.csv' }, 404, error('not_found'))
  await same({ path: '/me/portfolio', as: 5 }, 200)
}

async function simulations(): Promise<void> {
  // One path, one step, by hand: s = 0 ^ 0x9E3779B9 after one xorshift32 round.
  let s = 0x9e3779b9 | 0
  s ^= s << 13
  s ^= s >>> 17
  s ^= s << 5
  const p = Math.floor(50 + ((s >>> 0) / 2 ** 32 - 0.5) * 8)
  await same({ method: 'POST', path: '/markets/100/simulate', body: { paths: 1, steps: 1, seed: 0 } }, 200, {
    paths: 1, steps: 1, yes: 0, no: 0, undecided: 1, meanMilli: p * 1000, percentiles: [p, p, p, p, p],
  })
  for (const body of [
    { paths: 1000, steps: 200, seed: 42 },
    { paths: 5000, steps: 1000, seed: 4294967295 },
    { paths: 333, steps: 77, seed: 0x9e3779b9 },
    { paths: 100, steps: 50, seed: 1, extra: 'ignored' },
  ]) {
    const r = await same({ method: 'POST', path: '/markets/2/simulate', body }, 200)
    check(r.yes + r.no + r.undecided === body.paths, 'every path ends somewhere')
  }
  for (const body of [{ paths: 0, steps: 1, seed: 1 }, { paths: 1, steps: 1001, seed: 1 }, { paths: 1, steps: 1, seed: 4294967296 }, { paths: 1, steps: 1, seed: -1 }, { paths: 1, steps: 1 }]) {
    await same({ method: 'POST', path: '/markets/2/simulate', body }, 400, error('bad_request'))
  }
}

async function trading(): Promise<void> {
  const alice = await same({ method: 'POST', path: '/users', body: { name: 'alice' } }, 201, { id: 1001, name: 'alice', balance: 1000000, token: token(1001) })
  const bob = await same({ method: 'POST', path: '/users', body: { name: 'bob' } }, 201)
  await same({ method: 'POST', path: '/users', body: { name: 'alice' } }, 409, error('name_taken'))
  for (const name of ['', 'Alice', 'a b', 'x'.repeat(41), 7, null]) await same({ method: 'POST', path: '/users', body: { name } }, 400, error('bad_request'))
  // Postgres burns an identity value on the conflicting insert, so bob is 1002 and the next user would be 1004.
  check(alice.id === 1001 && bob.id === 1002, 'new ids')

  const orders = '/markets/150/orders'
  const order = { outcome: 'yes', price: 60, qty: 10 }
  await same({ method: 'POST', path: orders, body: order }, 401, error('unauthorized'))
  for (const authorization of [`Bearer ${token(1001).slice(0, -1)}0x`, `Bearer 1002.${token(1001).split('.')[1]}`, token(1001), 'Bearer ', `Bearer ${token(1001).toUpperCase()}`, 'Bearer 01.ab']) {
    await same({ method: 'POST', path: orders, body: order, authorization }, 401, error('unauthorized'))
  }
  await same({ method: 'POST', path: orders, body: order, as: 9999 }, 401, error('unauthorized'))
  await same({ method: 'POST', path: '/markets/999/orders', body: order, as: 1001 }, 404, error('not_found'))
  for (const raw of ['', '{', 'null', '[]', '["yes",60,10]', '"x"', '{"outcome":"yes","price":60}', '{"outcome":"maybe","price":60,"qty":1}', '{"outcome":"yes","price":"60","qty":1}', '{"outcome":"yes","price":60.5,"qty":1}', '{"outcome":"yes","price":0,"qty":1}', '{"outcome":"yes","price":100,"qty":1}', '{"outcome":"yes","price":60,"qty":10001}', '{"outcome":"yes","price":60,"qty":1}x', '{"outcome":null,"price":60,"qty":1}']) {
    await same({ method: 'POST', path: orders, raw, as: 1001 }, 400, error('bad_request'))
  }
  await same({ method: 'POST', path: orders, body: { outcome: 'yes', price: 99, qty: 10000 }, as: 1001 }, 201)
  await same({ method: 'POST', path: orders, body: { outcome: 'yes', price: 99, qty: 10000 }, as: 1001 }, 422, error('insufficient_funds'))

  // A clean book: resolve nothing, just use a market whose seeded orders alice's sweep has not touched.
  const m = '/markets/160/orders'
  const rest = await same({ method: 'POST', path: m, body: { outcome: 'yes', price: 49, qty: 10 }, as: 1002 }, 201)
  check(rest.fills.length === 0 && rest.order.status === 'open' && rest.balance === 1000000 - 490, 'a non-crossing order rests in escrow')
  const hit = await same({ method: 'POST', path: m, body: { outcome: 'no', price: 60, qty: 4 }, as: 7 }, 201)
  check(hit.fills.length === 1 && hit.fills[0].price === 51 && hit.fills[0].qty === 4 && hit.order.status === 'filled', 'the taker pays 100 - maker price')
  const own = await same({ method: 'POST', path: m, body: { outcome: 'no', price: 51, qty: 3 }, as: 1002 }, 201)
  check(own.fills.length === 0, 'no trading with yourself')
  const after = await same({ path: '/markets/160' }, 200)
  check(after.lastPrice === 49 && after.volume === 4, 'last price is what YES paid')

  await same({ method: 'DELETE', path: `/orders/${rest.order.id}`, as: 7 }, 403, error('forbidden'))
  await same({ method: 'DELETE', path: '/orders/99999999', as: 7 }, 404, error('not_found'))
  await same({ method: 'DELETE', path: `/orders/${rest.order.id}` }, 401, error('unauthorized'))
  const cancelled = await same({ method: 'DELETE', path: `/orders/${rest.order.id}`, as: 1002 }, 200)
  check(cancelled.order.remaining === 6 && cancelled.order.status === 'cancelled' && cancelled.balance === own.balance + 6 * 49, 'cancelling refunds what is left')
  await same({ method: 'DELETE', path: `/orders/${rest.order.id}`, as: 1002 }, 409, error('order_not_open'))
  const p = await same({ path: '/me/portfolio', as: 1002 }, 200)
  check(p.equity === p.balance + 4 * 49 + 3 * 51, 'equity marks the position and counts escrow')

  // A long deterministic walk through one market, sweeping many levels and makers.
  let r = 12345
  const next = (n: number) => (r = (Math.imul(r, 1103515245) + 12345) >>> 0) % n
  for (let i = 0; i < 150; i++) {
    const body = { outcome: next(2) === 0 ? 'yes' : 'no', price: 35 + next(40), qty: 1 + next(400) }
    await same({ method: 'POST', path: `/markets/${170 + next(3)}/orders`, body, as: 1 + next(1000) }, 201)
  }
  await same({ path: '/markets/170' }, 200)

  await same({ method: 'POST', path: '/markets/170/resolve', body: { outcome: 'yes' }, as: 5 }, 403, error('forbidden'))
  await same({ method: 'POST', path: '/markets/170/resolve', body: { outcome: 'x' }, as: 0 }, 400, error('bad_request'))
  for (const [id, outcome] of [[170, 'yes'], [171, 'no'], [1, 'yes']] as const) {
    const done = await same({ method: 'POST', path: `/markets/${id}/resolve`, body: { outcome }, as: 0 }, 200)
    check(done.market.outcome === outcome && done.paidUsers > 0, 'resolution pays someone')
  }
  await same({ method: 'POST', path: '/markets/170/resolve', body: { outcome: 'yes' }, as: 0 }, 409, error('market_closed'))
  await same({ method: 'POST', path: '/markets/170/orders', body: order, as: 5 }, 409, error('market_closed'))
  await same({ path: '/markets?status=resolved' }, 200)
}

async function digest(t: Target): Promise<string> {
  const [row] = await t.db`SELECT
    (SELECT md5(string_agg(u::text, '|' ORDER BY id)) FROM users u) || (SELECT md5(string_agg(o::text, '|' ORDER BY id)) FROM orders o WHERE id > 200000)
    || (SELECT md5(string_agg(p::text, '|' ORDER BY user_id, market_id)) FROM positions p) || (SELECT md5(string_agg(m::text, '|' ORDER BY id)) FROM markets m) AS d`
  return row.d
}

async function statements(t: Target): Promise<Map<string, number>> {
  const rows = await t.db`SELECT query, sum(calls)::int AS calls FROM pg_stat_statements s JOIN pg_database d ON d.oid = s.dbid
    WHERE d.datname = current_database() AND query NOT LIKE '%pg_stat_statements%' AND query NOT LIKE '%md5(%'
      -- Haskell's hasql sends these two whenever it connects, so at most once for each of the pool's 16 connections.
      AND NOT (query IN ('SET client_encoding = $1', 'SET client_min_messages TO $1') AND calls <= 16) GROUP BY query`
  // The drivers spell transaction control differently: `start transaction`, `BEGIN ISOLATION LEVEL ...`, `commit`.
  // Bun's SQL templates put a space of their own behind every parameter.
  const normal = (q: string) => /^(begin|start transaction|commit|rollback)\b/i.exec(q)?.[1]!.toUpperCase().replace('START TRANSACTION', 'BEGIN') ?? renumbered(q.replace(/(\$\d+) +/g, '$1'))
  const calls = new Map<string, number>()
  for (const row of rows) calls.set(normal(row.query), (calls.get(normal(row.query)) ?? 0) + row.calls)
  return calls
}

/** Numbers the parameters in order of appearance, as JDBC does. A repeated or missing one still shows. */
function renumbered(query: string): string {
  const order = [...new Set(query.match(/\$\d+/g))]
  return query.replace(/\$\d+/g, (parameter) => `$${order.indexOf(parameter) + 1}`)
}

async function invariants(t: Target): Promise<void> {
  const [row] = await t.db`SELECT
    (SELECT sum(balance) FROM users)::text AS cash,
    (SELECT coalesce(sum(price * remaining), 0) FROM orders WHERE status = 'open')::text AS escrow,
    (SELECT coalesce(sum(yes_qty), 0) FROM positions)::text AS yes, (SELECT coalesce(sum(no_qty), 0) FROM positions)::text AS no,
    (SELECT count(*) FROM orders y JOIN orders n USING (market_id) WHERE y.status = 'open' AND n.status = 'open' AND y.outcome = 'yes'
      AND n.outcome = 'no' AND y.price + n.price >= 100 AND y.user_id <> n.user_id)::int AS crossed`
  const total = Number(row.cash) + Number(row.escrow) + 100 * Number(row.yes)
  check(total === 100_000_000_000 + NEW_USERS * 1_000_000, `${t.name}: money is conserved, off by ${total - 100_000_000_000 - NEW_USERS * 1_000_000}`)
  check(row.yes === row.no, `${t.name}: as many YES as NO contracts`)
  check(row.crossed === 0, `${t.name}: ${row.crossed} pairs of open orders should have matched`)
}

/** 64 clients trade and cancel at once. Order is not reproducible, so only the invariants are compared. */
async function hammer(t: Target): Promise<void> {
  const statuses = new Map<number, number>()
  await Promise.all(Array.from({ length: 64 }, async (_, worker) => {
    let r = worker + 1
    const next = (n: number) => (r = (Math.imul(r, 1103515245) + 12345) >>> 0) % n
    for (let i = 0; i < 30; i++) {
      const as = 1 + next(20)
      const body = { outcome: next(2) === 0 ? 'yes' : 'no', price: 40 + next(25), qty: 1 + next(50) }
      const placed = await call(t, { method: 'POST', path: `/markets/${180 + next(4)}/orders`, body, as })
      statuses.set(placed.status, (statuses.get(placed.status) ?? 0) + 1)
      if (placed.status !== 201 || next(3) !== 0) continue
      const undo = await call(t, { method: 'DELETE', path: `/orders/${JSON.parse(placed.body).order.id}`, as })
      check(undo.status === 200 || undo.status === 409, `${t.name}: hammer cancel gave ${undo.status}`)
    }
  }))
  check(statuses.size === 1 && statuses.get(201) === 64 * 30, `${t.name}: hammer statuses ${JSON.stringify([...statuses])}`)
}

/** Drivers send statements of their own when they connect. Those must not be counted. */
async function waitUntilUp(t: Target): Promise<void> {
  const deadline = performance.now() + 30_000
  while (!(await fetch(`${t.url}/healthz`).then((res) => res.ok, () => false))) {
    if (performance.now() > deadline) throw new Error(`${t.name} did not start within 30 seconds`)
    await Bun.sleep(50)
  }
}

await Promise.all(targets.map(waitUntilUp))
for (const t of targets) await t.db`SELECT pg_stat_statements_reset()`
await reads()
await simulations()
await trading()
const digests = await Promise.all(targets.map(digest))
digests.forEach((d, i) => check(d === digests[0], `${targets[i]!.name}: final database differs from ${targets[0]!.name}`))
const all = await Promise.all(targets.map(statements))
all.forEach((s, i) => {
  // JDBC and Caqti prepare these, and Postgres counts a prepared one only the first time that a connection runs it.
  const name = targets[i]!.name
  const uncounted = name.startsWith('java') ? ['COMMIT', 'ROLLBACK'] : name === 'ocaml' ? ['BEGIN', 'COMMIT', 'ROLLBACK'] : []
  for (const q of new Set([...s.keys(), ...all[0]!.keys()])) {
    if (!uncounted.includes(q)) check(s.get(q) === all[0]!.get(q), `${targets[i]!.name}: ran ${s.get(q) ?? 0} times, ${targets[0]!.name} ${all[0]!.get(q) ?? 0}: ${q.slice(0, 110)}`)
  }
})
for (const t of targets) await invariants(t)
await Promise.all(targets.map(hammer))
for (const t of targets) await invariants(t)

console.log(`${checks - failures}/${checks} checks passed on ${targets.map((t) => t.name).join(', ')}`)
process.exit(failures === 0 ? 0 : 1)
