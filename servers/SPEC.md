# Servers

Three small services for what the batch projects cannot show: outbound I/O under a deadline, memory per idle connection, and how many services fit on one box.
All listen on `PORT` (8080) and answer `GET /healthz` with 200 `{"ok":true}`. Unknown routes are 404 `{"error":"not_found"}`. TypeScript shares each service's core; `servers/http/{node,bun}.ts` adapt it.

## bid

An exchange that asks several DSPs for a price and must answer in time. `DSPS` is a comma-separated list of URLs, `DEADLINE_MS` (50) the time for all of them together.

- `POST /bid` `{id,screenId,floorCents,category}`; 400 `{"error":"bad_request"}` if a field is missing or mistyped.
- Forwards the same four fields to every DSP whose breaker is closed, concurrently, on kept-alive connections. 200 `{priceCents,adId}` is a bid if `priceCents` is at least the floor; 204, or a price below the floor, is a no-bid. Any other status, malformed JSON, a broken connection or the deadline is a failure.
- Breaker, per DSP: 10 failures in a row open it for 1 second; one success resets the count.
- The highest price wins, the lower DSP index on ties, and pays the second price or the floor.
- 200 `{id,winner:{dsp,adId,priceCents}|null,bids,noBids,failures,skipped}`.

## push

- `GET /ws`: a WebSocket. Every text message is echoed to its sender.
- `GET /events`: server-sent events.
- `POST /broadcast`: sends the body as a text message to every WebSocket and as `data: <body>\n\n` to every event stream, and answers 200 `{"ok":true}`.

## tiny

A session store, the kind of service nobody wants to spend 100 MB on. `PUT /kv/:key` with a JSON object `{value}` (a string) stores it and answers 200 `{key,version}`, the version counting that key's writes from 1. `GET /kv/:key` answers 200 `{key,value,version}` or 404.

## Bun's own library

`<service>/bun/main.ts` uses `Bun.serve` directly, without the adapter: `routes` with typed `params`, a fixed `Response` for `/healthz`, the `error` hook and `req.json()`.

- `bid` shares its core with the others, as it already calls nothing but `fetch`, `AbortSignal.timeout` and `JSON`.
- `push` writes events to `type: 'direct'` streams.
- `tiny` stores `/kv/a%20b` under `a b`, as Go does: the router decodes parameters. The shared TypeScript core keeps `a%20b`.
