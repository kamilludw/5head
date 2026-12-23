import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const DEVICES = 2000
const CAMPAIGNS = 60
const REQUESTS = 100_000

const HOUR = 3600
const DAY = 86_400
const SWEEP_SECONDS = 7200
const NONE = 0xffffffff

type Campaign = { perHour: number; perDay: number; served: number; refusedByHour: number; refusedByDay: number }
type Verdict = 'free' | 'hour' | 'day'

/** When one campaign was shown to one device within the last day, oldest first. */
class Servings {
  private readonly times: number[] = []

  get count(): number {
    return this.times.length
  }

  add(now: number): void {
    this.times.push(now)
  }

  /** Forgets what is older than a day and returns how many that were. */
  expire(now: number): number {
    const before = this.times.length
    while (this.times.length > 0 && this.times[0]! <= now - DAY) this.times.shift()
    return before - this.times.length
  }

  countLastHour(now: number): number {
    let first = this.times.length
    while (first > 0 && this.times[first - 1]! > now - HOUR) first--
    return this.times.length - first
  }
}

class Caps {
  private readonly devices = new Map<string, Map<number, Servings>>()

  check(device: string, id: number, { perHour, perDay }: Campaign, now: number): Verdict {
    const servings = this.devices.get(device)?.get(id)
    if (servings === undefined) return 'free'
    servings.expire(now)
    if (servings.count >= perDay) return 'day'
    return servings.countLastHour(now) >= perHour ? 'hour' : 'free'
  }

  add(device: string, id: number, now: number): void {
    let campaigns = this.devices.get(device)
    if (campaigns === undefined) {
      campaigns = new Map()
      this.devices.set(device, campaigns)
    }
    let servings = campaigns.get(id)
    if (servings === undefined) {
      servings = new Servings()
      campaigns.set(id, servings)
    }
    servings.add(now)
  }

  sweep(now: number): { dropped: number; devices: number; entries: number } {
    let dropped = 0
    let entries = 0
    for (const [device, campaigns] of this.devices) {
      for (const [id, servings] of campaigns) {
        dropped += servings.expire(now)
        if (servings.count === 0) campaigns.delete(id)
      }
      entries += campaigns.size
      if (campaigns.size === 0) this.devices.delete(device)
    }
    return { dropped, devices: this.devices.size, entries }
  }
}

function drawCampaign(rng: Rng): Campaign {
  const perHour = 1 + rng.below(3)
  return { perHour, perDay: perHour + rng.below(6), served: 0, refusedByHour: 0, refusedByDay: 0 }
}

/** An index below `n`; low ones are more likely. */
function drawSkewed(rng: Rng, n: number): number {
  const u = rng.float()
  return Math.floor(u * u * n)
}

/** Serves the first candidate that is under its caps. */
function serve(caps: Caps, campaigns: Campaign[], device: string, candidates: number[], now: number): number | undefined {
  for (const id of candidates) {
    const campaign = campaigns[id]!
    const verdict = caps.check(device, id, campaign, now)
    if (verdict === 'free') {
      caps.add(device, id, now)
      campaign.served++
      return id
    }
    if (verdict === 'hour') campaign.refusedByHour++
    else campaign.refusedByDay++
  }
  return undefined
}

const deviceRng = new Rng(31)
const devices = Array.from({ length: DEVICES }, () => {
  const high = deviceRng.next().toString(16).padStart(8, '0')
  return high + deviceRng.next().toString(16).padStart(8, '0')
})

run((i) => {
  const rng = new Rng(i)
  const campaigns = Array.from({ length: CAMPAIGNS }, () => drawCampaign(rng))
  const caps = new Caps()
  const hash = new Hash()
  let now = 0
  let nextSweep = SWEEP_SECONDS
  for (let n = 0; n < REQUESTS; n++) {
    now += rng.below(5)
    const device = devices[drawSkewed(rng, DEVICES)]!
    const candidates = Array.from({ length: 2 + rng.below(5) }, () => drawSkewed(rng, CAMPAIGNS))
    if (now >= nextSweep) {
      const { dropped, devices, entries } = caps.sweep(now)
      hash.add(dropped)
      hash.add(devices)
      hash.add(entries)
      nextSweep += SWEEP_SECONDS
    }
    hash.add(serve(caps, campaigns, device, candidates, now) ?? NONE)
  }
  for (const { served, refusedByHour, refusedByDay } of campaigns) {
    hash.add(served)
    hash.add(refusedByHour)
    hash.add(refusedByDay)
  }
  return hash.value
})
