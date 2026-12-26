# 5head: the app every runtime implements

A play-money prediction market. Traders buy YES or NO contracts on a question; a contract pays 100 cents if it is right, 0 otherwise.
Every implementation must return byte-identical bodies for the same request sequence on the same seed. `spec/conformance.ts` enforces it.

## Rules of the comparison

- Same SQL text, same number of round trips, same pool size. `conformance.ts` compares `pg_stat_statements` across implementations.
- JDBC numbers the parameters itself, in order of appearance, so three `UPDATE`s have other numbers in Java.
- Npgsql sends `BEGIN` together with the first statement of a transaction, and has no setting against it, so C# has one round trip fewer there.
- No cache, no ORM. The HTTP layer is what the runtime ships with: `node:http`, `Bun.serve`, `net/http`, ASP.NET Core; axum for Rust, warp for Haskell, httpun on Eio for OCaml and Jetty for Java, which ship none or one that isn't meant for production.
- Node and Bun share `ts/src/{app,domain,auth}.ts`. Only the HTTP and Postgres adapters differ.
- No tuning for one runtime alone: no custom allocators, GC flags, or hand-specialised hot loops.

## Money

- Integers only, in cents. A YES buy at `p` matches a NO buy at `q` when `p + q >= 100`; together they mint one YES and one NO contract.
- The taker pays `100 - makerPrice` per filled contract, plus `price` per contract left resting (escrow).
- Invariant: `sum(balance) + sum(open price * remaining) + 100 * sum(yes_qty)` never changes, except by the 1,000,000 a new user gets. `sum(yes_qty) = sum(no_qty)` per market.

## Environment

`PORT` (8080), `DATABASE_URL`, `AUTH_SECRET`, `POOL_SIZE` (16).

## Conventions

- JSON, keys in the order shown, no whitespace, integers only. Errors are `{"error":"<code>"}`.
- Token: `<userId>.<lowercase hex HMAC-SHA256(AUTH_SECRET, "<userId>")>`, sent as `Authorization: Bearer <token>`. User id 0 is the admin. Missing or wrong: 401 `unauthorized`.
- A path id that is not `[1-9][0-9]{0,8}` is 404 `not_found`; so is an unknown route.
- Bad JSON, a missing or wrongly typed field, or a value out of range is 400 `bad_request`. Unknown fields are ignored. Not specified, because the JSON parsers disagree: `10.0` for an integer, duplicate keys.
- Checks run in this order: auth, path id, body, then the database.

## Endpoints

| Route | Response |
| --- | --- |
| `GET /healthz` | 200 `{"ok":true}` |
| `POST /users` `{name}` | 201 `{id,name,balance,token}`. `name` is `[a-z0-9_-]{1,40}`. 409 `name_taken` |
| `GET /markets?status&category&after&limit` | 200 `{markets:[Market],next}`. By id ascending, `id > after`. `limit` 1..100, default 20. `next` is the last id if the page is full, else null |
| `GET /markets/:id` | 200 Market plus `book:{yes:[{price,qty}],no:[...]}`, best 10 price levels, highest first |
| `POST /markets/:id/orders` `{outcome,price,qty}` | auth. 201 `{order,fills:[{tradeId,price,qty}],balance}`. `price` 1..99, `qty` 1..10000; the fill price is what the taker paid. 404, 409 `market_closed`, 422 `insufficient_funds` (`price * qty > balance`) |
| `DELETE /orders/:id` | auth. 200 `{order,balance}`; refunds the escrow. 404, 403 `forbidden` (not yours), 409 `order_not_open` |
| `GET /me/portfolio` | auth. 200 `{balance,equity,positions:[{marketId,slug,yes,no,value}],openOrders:[{id,marketId,outcome,price,remaining}]}` |
| `GET /markets/:id/analytics?bucket` | 200 `{trades,lastPrice,vwapMilli,candles:[{t,o,h,l,c,v}],topTraders:[{userId,volume,pnl}]}`. `bucket` seconds 1..86400, default 3600 |
| `POST /markets/:id/simulate` `{paths,steps,seed}` | 200 `{paths,steps,yes,no,undecided,meanMilli,percentiles}`. `paths` 1..100000, `steps` 1..1000, `seed` 0..2^32-1 |
| `POST /markets/:id/resolve` `{outcome}` | admin, else 403 `forbidden`. 200 `{market,paidUsers,paidTotal}`. 409 `market_closed` |
| `GET /markets/:id/trades.csv` | 200 `text/csv`, streamed in batches of 1000 rows |

Market: `{id,slug,question,category,status,outcome,lastPrice,volume}`. Order: `{id,marketId,outcome,price,qty,remaining,status}`.

### Matching

Makers are the open orders of the opposite outcome with `price >= 100 - takerPrice`, not the taker's own, best price first, then oldest.
`trades.yes_price` is what the YES side paid. `lastPrice` becomes the `yes_price` of the last fill; `volume` grows by the filled quantity.

Locks: market row first, then user rows in id order, all `FOR NO KEY UPDATE`. `FOR UPDATE` would deadlock against the foreign-key locks that inserting a trade takes on its makers.

### Portfolio

A position is worth `yes * last + no * (100 - last)`, with `last = 50` if the market never traded. `equity = balance + value of positions + escrow`. Positions by market id, orders by id descending.

### Analytics

Over the market's latest 2000 trades, oldest first, computed in the app, not in SQL. A new candle starts when `t - t % bucket` changes.
`vwapMilli = floor(1000 * sum(price * qty) / sum(qty))`, 0 with no trades. `pnl` marks every trade to `lastPrice`: `qty * (last - p)` for the YES side, the negative for NO. Top 10 by volume descending, then user id.

### Simulation

Doubles, evaluated strictly left to right with no fused multiply-add (Go fuses on arm64 unless told not to).

```
s = seed ^ 0x9E3779B9, or 1 if that is 0            # uint32, one stream for all paths
for each path:
  p = lastPrice or 50
  for each step:
    s ^= s << 13; s ^= s >> 17; s ^= s << 5         # xorshift32
    p = p + (s / 4294967296 - 0.5) * 8
    if p <= 0:   no += 1;  bucket = 0;   stop
    if p >= 100: yes += 1; bucket = 100; stop
  otherwise undecided += 1; bucket = floor(p)
```

`meanMilli = floor(1000 * sum(bucket) / paths)`. `percentiles` holds the 5th, 25th, 50th, 75th and 95th: the smallest bucket whose cumulative count reaches `ceil(paths * q / 100)`.

### Resolution

Cancels open orders and refunds their escrow, pays 100 per winning contract, deletes the market's positions. Payouts are summed per user in the app. `paidUsers` counts users who got more than 0.

## Bun's own library

`bun/` is the same app written for Bun alone. It shares only `ts/src/{domain,config}.ts`, and has no npm package and no `node:` import.

| `ts/src` | `bun/` |
| --- | --- |
| Route table and adapter | `routes` of `Bun.serve` with typed `params`, a fixed `Response` for `/healthz`, the `error` hook |
| `sql.unsafe` with parameter arrays | `Bun.SQL` templates and `sql.begin` |
| Row to object by hand | `transform: SQL.camel`; `.values()` for the CSV |
| `ReadableStream` over a generator | The async generator is the body |
| `createHmac`, `timingSafeEqual` of `node:crypto` | `Bun.CryptoHasher` with a key, the global `crypto.timingSafeEqual` |

- Answers, statements and round trips are the same. A template puts a space of its own behind every parameter, which `conformance.ts` ignores.
- Three `UPDATE`s stay `sql.unsafe`: their text has `$2` before `$1`, and a template numbers parameters in order of appearance.
