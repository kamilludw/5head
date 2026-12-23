import { type Handler, badRequest, notFound, ok, parseObject } from '../../http/types.ts'

type BidRequest = { id: string; screenId: number; floorCents: number; category: number }
type Bid = { dsp: number; adId: string; priceCents: number }
type Outcome = Bid | 'no-bid' | 'failure'

const FAILURES_TO_OPEN = 10
const OPEN_MS = 1000

class Breaker {
  private failures = 0
  private openUntil = 0

  allows(now: number): boolean {
    return now >= this.openUntil
  }

  record(succeeded: boolean, now: number): void {
    if (succeeded) {
      this.failures = 0
      return
    }
    this.failures++
    if (this.failures >= FAILURES_TO_OPEN) this.openUntil = now + OPEN_MS
  }
}

type Dsp = { index: number; url: string; breaker: Breaker }

const deadlineMs = Number(process.env.DEADLINE_MS ?? 50)
const dsps: Dsp[] = (process.env.DSPS ?? '')
  .split(',')
  .filter((url) => url !== '')
  .map((url, index) => ({ index, url, breaker: new Breaker() }))

export const handler: Handler = async ({ method, path, body }) => {
  if (path === '/healthz') return ok
  if (path !== '/bid' || method !== 'POST') return notFound
  const request = parseRequest(await body())
  if (request === null) return badRequest

  const now = performance.now()
  const open = dsps.filter((dsp) => dsp.breaker.allows(now))
  const payload = JSON.stringify(request)
  const signal = AbortSignal.timeout(deadlineMs)
  const outcomes = await Promise.all(open.map((dsp) => ask(dsp, payload, request.floorCents, signal)))
  return { status: 200, json: { id: request.id, ...settle(outcomes, request.floorCents), skipped: dsps.length - open.length } }
}

function parseRequest(text: string): BidRequest | null {
  const value = parseObject(text)
  if (value === null) return null
  const { id, screenId, floorCents, category } = value
  if (typeof id !== 'string' || !isInt(screenId) || !isInt(floorCents) || !isInt(category)) return null
  return { id, screenId, floorCents, category }
}

function isInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isInteger(value)
}

async function ask(dsp: Dsp, payload: string, floorCents: number, signal: AbortSignal): Promise<Outcome> {
  const outcome = await call(dsp, payload, floorCents, signal)
  dsp.breaker.record(outcome !== 'failure', performance.now())
  return outcome
}

async function call(dsp: Dsp, payload: string, floorCents: number, signal: AbortSignal): Promise<Outcome> {
  try {
    const headers = { 'content-type': 'application/json' }
    const response = await fetch(dsp.url, { method: 'POST', headers, body: payload, signal })
    const text = await response.text()
    if (response.status === 204) return 'no-bid'
    if (response.status !== 200) return 'failure'
    const value = parseObject(text)
    if (value === null || !isInt(value.priceCents) || typeof value.adId !== 'string') return 'failure'
    return value.priceCents < floorCents ? 'no-bid' : { dsp: dsp.index, adId: value.adId, priceCents: value.priceCents }
  } catch {
    return 'failure'
  }
}

function settle(outcomes: Outcome[], floorCents: number) {
  let best: Bid | null = null
  let second = floorCents
  let bids = 0
  let noBids = 0
  let failures = 0
  for (const outcome of outcomes) {
    if (outcome === 'no-bid') {
      noBids++
    } else if (outcome === 'failure') {
      failures++
    } else {
      bids++
      if (best === null || outcome.priceCents > best.priceCents) {
        if (best !== null) second = best.priceCents
        best = outcome
      } else if (outcome.priceCents > second) {
        second = outcome.priceCents
      }
    }
  }
  const winner = best === null ? null : { dsp: best.dsp, adId: best.adId, priceCents: second }
  return { winner, bids, noBids, failures }
}
