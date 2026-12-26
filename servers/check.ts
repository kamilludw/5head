// Runs every variant of the three services against the same calls and compares the answers with the spec.
// Usage, inside the 5head image: bun servers/check.ts [variant ...]
import { SERVICE_VARIANTS, type Variant, serverCommand } from '../suite/variants.ts'

const PORT = 8080
const base = `http://127.0.0.1:${PORT}`
let failures = 0
const wanted = process.argv.slice(2)
const variants = wanted.length === 0 ? SERVICE_VARIANTS : SERVICE_VARIANTS.filter((variant) => wanted.includes(variant))

// On a Mac the repository is a shared folder. A large program that is still being read from it answers too late.
await Bun.$`cp -r /repo/out/servers /tmp/servers`

function equal(label: string, got: unknown, want: unknown): void {
  if (JSON.stringify(got) === JSON.stringify(want)) return
  failures++
  console.error(`FAIL ${label}\n  got  ${JSON.stringify(got)}\n  want ${JSON.stringify(want)}`)
}

async function call(method: string, path: string, body?: string): Promise<[number, string]> {
  const headers = { 'content-type': 'application/json' }
  const res = await fetch(base + path, { method, headers, ...(body === undefined ? {} : { body }) })
  return [res.status, await res.text()]
}

async function withServer(service: string, variant: Variant, env: Record<string, string>, test: (label: string) => Promise<void>) {
  const server = Bun.spawn(serverCommand(`/tmp/servers/${service}`, variant), { env: { ...process.env, PORT: String(PORT), ...env }, stdout: 'inherit', stderr: 'inherit' })
  try {
    while (!(await fetch(`${base}/healthz`).then((r) => r.ok, () => false))) await Bun.sleep(5)
    const label = `${service} ${variant}`
    equal(`${label} healthz`, await call('GET', '/healthz'), [200, '{"ok":true}'])
    equal(`${label} unknown route`, await call('GET', '/nope'), [404, '{"error":"not_found"}'])
    await test(label)
  } finally {
    server.kill('SIGKILL')
    await server.exited
  }
}

async function checkTiny(label: string): Promise<void> {
  equal(`${label} miss`, await call('GET', '/kv/a'), [404, '{"error":"not_found"}'])
  equal(`${label} write`, await call('PUT', '/kv/a', '{"value":"né \\"1\\""}'), [200, '{"key":"a","version":1}'])
  equal(`${label} rewrite`, await call('PUT', '/kv/a', '{"value":"two <&>"}'), [200, '{"key":"a","version":2}'])
  equal(`${label} read`, await call('GET', '/kv/a'), [200, '{"key":"a","value":"two <&>","version":2}'])
  for (const bad of ['', '{', '{}', '{"value":1}', 'null']) {
    equal(`${label} bad write ${bad}`, await call('PUT', '/kv/a', bad), [400, '{"error":"bad_request"}'])
  }
}

type Answer = { status: number; body?: string; delayMs?: number }
let answers: Answer[] = []
const calls = [0, 0, 0, 0]
const dsps = Bun.serve({
  port: 9000,
  async fetch(req) {
    const index = Number(new URL(req.url).pathname.slice(1))
    calls[index]!++
    const body = (await req.json()) as Record<string, unknown>
    if (Object.keys(body).join() !== 'id,screenId,floorCents,category') return new Response('fields', { status: 500 })
    const answer = answers[index]!
    if (answer.delayMs !== undefined) await Bun.sleep(answer.delayMs)
    return new Response(answer.body ?? null, { status: answer.status })
  },
})

const bid = (priceCents: number): Answer => ({ status: 200, body: JSON.stringify({ adId: `ad-${priceCents}`, priceCents, extra: 1 }) })
const request = '{"id":"r1","screenId":5,"floorCents":100,"category":3,"site":"x"}'

async function checkBid(label: string): Promise<void> {
  const ask = async (name: string, given: Answer[], want: object) => {
    answers = given
    equal(`${label} ${name}`, await call('POST', '/bid', request), [200, JSON.stringify({ id: 'r1', ...want })])
  }
  const noBid = { status: 204 }
  // The JVM loads so many classes for its first bids that they miss the deadline, correctly. Ten would open the breakers.
  answers = [noBid, noBid, noBid, noBid]
  for (let i = 0; i < 9; i++) {
    const [, body] = await call('POST', '/bid', request)
    if (body.includes('"failures":0')) break
  }
  await ask('second price', [bid(300), bid(500), bid(400), noBid], { winner: { dsp: 1, adId: 'ad-500', priceCents: 400 }, bids: 3, noBids: 1, failures: 0, skipped: 0 })
  await ask('tie', [noBid, bid(500), bid(500), bid(200)], { winner: { dsp: 1, adId: 'ad-500', priceCents: 500 }, bids: 3, noBids: 1, failures: 0, skipped: 0 })
  await ask('floor', [bid(99), bid(100), noBid, noBid], { winner: { dsp: 1, adId: 'ad-100', priceCents: 100 }, bids: 1, noBids: 3, failures: 0, skipped: 0 })
  await ask('nobody', [noBid, noBid, noBid, noBid], { winner: null, bids: 0, noBids: 4, failures: 0, skipped: 0 })
  const start = performance.now()
  const broken = [{ status: 500, body: 'x' }, { status: 200, body: '{"adId":"a"' }, { ...bid(900), delayMs: 400 }, bid(150)]
  await ask('failures', broken, { winner: { dsp: 3, adId: 'ad-150', priceCents: 100 }, bids: 1, noBids: 0, failures: 3, skipped: 0 })
  const took = performance.now() - start
  equal(`${label} answers at the deadline (took ${took.toFixed(0)} ms)`, took > 45 && took < 150, true)

  // One success resets the count: nine more failures, a success, then ten in a row to open.
  for (let i = 0; i < 8; i++) await call('POST', '/bid', request)
  await ask('reset', [bid(100), bid(100), bid(100), bid(100)], { winner: { dsp: 0, adId: 'ad-100', priceCents: 100 }, bids: 4, noBids: 0, failures: 0, skipped: 0 })
  answers = [{ status: 500 }, noBid, noBid, noBid]
  for (let i = 0; i < 10; i++) await call('POST', '/bid', request)
  const before = calls[0]
  await ask('open breaker', answers, { winner: null, bids: 0, noBids: 3, failures: 0, skipped: 1 })
  equal(`${label} an open breaker sends nothing`, calls[0], before)
  await Bun.sleep(1050)
  await ask('trial after a second', [bid(700), noBid, noBid, noBid], { winner: { dsp: 0, adId: 'ad-700', priceCents: 100 }, bids: 1, noBids: 3, failures: 0, skipped: 0 })
  for (const bad of ['', '[]', '{"id":"r1"}', request.replace('5', '"5"')]) {
    equal(`${label} bad request ${bad}`, await call('POST', '/bid', bad), [400, '{"error":"bad_request"}'])
  }
}

async function checkPush(label: string): Promise<void> {
  const received: string[] = []
  const sockets = await Promise.all([1, 2].map((n) => new Promise<WebSocket>((resolve, reject) => {
    const socket = new WebSocket(`ws://127.0.0.1:${PORT}/ws`)
    socket.onopen = () => resolve(socket)
    socket.onerror = reject
    socket.onmessage = (event) => received.push(`ws${n}:${event.data}`)
  })))
  const stop = new AbortController()
  const events = await fetch(`${base}/events`, { signal: stop.signal })
  equal(`${label} event stream`, events.headers.get('content-type')?.split(';')[0], 'text/event-stream')
  void (async () => {
    const decoder = new TextDecoder()
    for await (const chunk of events.body!) received.push(`sse:${decoder.decode(chunk)}`)
  })().catch(() => {})
  sockets[0]!.send('écho')
  await Bun.sleep(100)
  equal(`${label} echo`, received, ['ws1:écho'])
  received.length = 0
  await Bun.sleep(100)
  equal(`${label} broadcast`, await call('POST', '/broadcast', 'hello'), [200, '{"ok":true}'])
  await Bun.sleep(150)
  equal(`${label} everyone hears it`, received.sort(), ['sse:data: hello\n\n', 'ws1:hello', 'ws2:hello'])
  stop.abort()
  sockets[0]!.close()
  await Bun.sleep(100)
  received.length = 0
  equal(`${label} broadcast after a leave`, await call('POST', '/broadcast', 'again'), [200, '{"ok":true}'])
  await Bun.sleep(150)
  equal(`${label} only who is left hears it`, received, ['ws2:again'])
  sockets[1]!.close()
}

const DSPS = [0, 1, 2, 3].map((i) => `http://127.0.0.1:9000/${i}`).join(',')
for (const variant of variants) {
  await withServer('tiny', variant, {}, checkTiny)
  await withServer('bid', variant, { DSPS, DEADLINE_MS: '50' }, checkBid)
  await withServer('push', variant, {}, checkPush)
}
dsps.stop(true)
console.log(failures === 0 ? `ok: tiny, bid and push behave the same in ${variants.join(', ')}` : `${failures} failures`)
if (wanted.length === 0) await Bun.write('/repo/out/checks/servers.json', `${JSON.stringify({ ok: failures === 0, at: new Date().toISOString() })}\n`)
process.exit(failures === 0 ? 0 : 1)

export {} // a module, so that it may use top-level await
