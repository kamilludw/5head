import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const SCREENS = 3000
const DAYS = 42
const HOURS = DAYS * 24
const WEEK = 168
const EVENTS = 3000

/** Bit 0 is Monday. */
const WEEKDAYS = [0b1111111, 0b1111111, 0b0011111, 0b1100000]
const DAYPARTS = [
  { from: 6, to: 10 },
  { from: 10, to: 16 },
  { from: 16, to: 20 },
  { from: 20, to: 24 },
  { from: 6, to: 20 },
  { from: 0, to: 24 },
]

type Daypart = { from: number; to: number }
type Request = { screens: number[]; days: number[]; daypart: Daypart; share: number }
type Conflict = { screen: number; hour: number }
type Availability = { lowestFree: number; freeImpressions: number; freeScreens: number }

/** The hours of the daypart in which the screen is open; may be empty. */
function openHours(screen: number, { from, to }: Daypart): Daypart {
  const { openHour, closeHour } = pool[screen]!
  return { from: Math.max(from, openHour), to: Math.min(to, closeHour) }
}

class Calendar {
  /** Percent, one row of HOURS per screen. */
  private readonly free = new Uint8Array(SCREENS * HOURS).fill(100)

  /** All or nothing: returns what is in the way, if anything. */
  hold(request: Request): Conflict | undefined {
    const conflict = this.findConflict(request)
    if (conflict === undefined) this.change(request, -request.share)
    return conflict
  }

  release(request: Request): void {
    this.change(request, request.share)
  }

  query({ screens, days, daypart, share }: Request): Availability {
    const { free } = this
    let lowestFree = 100
    let weighted = 0
    let freeScreens = 0
    for (const screen of screens) {
      const { from, to } = openHours(screen, daypart)
      let lowest = 100
      for (const day of days) {
        const row = screen * HOURS + day * 24
        const weekRow = screen * WEEK + (day % 7) * 24
        for (let hour = from; hour < to; hour++) {
          const share = free[row + hour]!
          lowest = Math.min(lowest, share)
          weighted += expected[weekRow + hour]! * share
        }
      }
      lowestFree = Math.min(lowestFree, lowest)
      if (lowest >= share) freeScreens++
    }
    return { lowestFree, freeImpressions: Math.floor(weighted / 100), freeScreens }
  }

  freeByScreen(): number[] {
    return pool.map((_, screen) => this.free.subarray(screen * HOURS, (screen + 1) * HOURS).reduce((sum, share) => sum + share, 0))
  }

  private findConflict({ screens, days, daypart, share }: Request): Conflict | undefined {
    const { free } = this
    for (const screen of screens) {
      const { from, to } = openHours(screen, daypart)
      for (const day of days) {
        const row = screen * HOURS + day * 24
        for (let hour = from; hour < to; hour++) {
          if (free[row + hour]! < share) return { screen, hour: day * 24 + hour }
        }
      }
    }
    return undefined
  }

  private change({ screens, days, daypart }: Request, difference: number): void {
    const { free } = this
    for (const screen of screens) {
      const { from, to } = openHours(screen, daypart)
      for (const day of days) {
        const row = screen * HOURS + day * 24
        for (let hour = from; hour < to; hour++) free[row + hour]! += difference
      }
    }
  }
}

function drawRequest(rng: Rng): Request {
  const candidates = screensByCountry[rng.below(12)]!
  const count = Math.min(20 + rng.below(100), candidates.length)
  const first = rng.below(candidates.length - count + 1)
  const firstDay = rng.below(DAYS)
  const dayCount = 1 + rng.below(Math.min(28, DAYS - firstDay))
  const weekdays = WEEKDAYS[rng.below(4)]!
  const days: number[] = []
  for (let day = firstDay; day < firstDay + dayCount; day++) if ((weekdays >> (day % 7)) & 1) days.push(day)
  return {
    screens: candidates.slice(first, first + count),
    days,
    daypart: DAYPARTS[rng.below(6)]!,
    share: 5 * (1 + rng.below(8)),
  }
}

const pool = makePool(SCREENS, 5)
const expected = new Int32Array(SCREENS * WEEK)
for (const [i, screen] of pool.entries()) expected.set(hourlyImpressions(screen), i * WEEK)
const screensByCountry = COUNTRIES.map((country) => pool.flatMap((s, i) => (s.country === country ? [i] : [])))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  const calendar = new Calendar()
  const holds: Request[] = []
  for (let n = 0; n < EVENTS; n++) {
    const event = rng.below(10)
    if (event < 5) {
      const request = drawRequest(rng)
      const conflict = calendar.hold(request)
      if (conflict === undefined) {
        holds.push(request)
        hash.add(0)
      } else {
        hash.add(1)
        hash.add(conflict.screen)
        hash.add(conflict.hour)
      }
    } else if (event < 7) {
      if (holds.length === 0) continue
      const at = rng.below(holds.length)
      calendar.release(holds[at]!)
      const last = holds.pop()!
      if (at < holds.length) holds[at] = last
      hash.add(at)
    } else {
      const { lowestFree, freeImpressions, freeScreens } = calendar.query(drawRequest(rng))
      hash.add(lowestFree)
      hash.add(freeImpressions)
      hash.add(Math.floor(freeImpressions / 2 ** 32))
      hash.add(freeScreens)
    }
  }
  hash.add(holds.length)
  for (const free of calendar.freeByScreen()) hash.add(free)
  return hash.value
})
