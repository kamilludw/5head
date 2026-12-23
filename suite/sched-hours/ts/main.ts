import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const SCREENS = 12_000
const CAMPAIGNS = 60
const WINDOW_DAYS = 21
/** From the start of the window to the Sunday of the change. */
const DAYS_BEFORE_CHANGE = 13
const MINUTES_PER_DAY = 1440
const QUARTER = 15
const MARCH = 3
const OCTOBER = 10

/** Minutes; `to` is exclusive. Whether they are local or UTC depends on where it is used. */
type Interval = { from: number; to: number }

type Zone = { offset: number; hasSummerTime: boolean }
const ZONES: Zone[] = [
  { offset: -60, hasSummerTime: true },
  { offset: 0, hasSummerTime: true },
  { offset: 60, hasSummerTime: true },
  { offset: 120, hasSummerTime: true },
  { offset: 0, hasSummerTime: false },
  { offset: 180, hasSummerTime: false },
]

/** The day number of a date. Years start in March here, which puts the leap day last. */
function daysFromCivil(year: number, month: number, day: number): number {
  const y = month > 2 ? year : year - 1
  const monthsSinceMarch = (month + 9) % 12
  const leapDays = Math.floor(y / 4) - Math.floor(y / 100) + Math.floor(y / 400)
  return 365 * y + leapDays + Math.floor((153 * monthsSinceMarch + 2) / 5) + day - 1 - 719_468
}

/** The last Sunday of a month with 31 days. */
function lastSunday(year: number, month: number): number {
  const last = daysFromCivil(year, month, 31)
  // 1970-01-01 was a Thursday.
  return last - ((last + 4) % 7)
}

/** When summer time is in force in a year, in UTC. */
function summerTime(year: number): Interval {
  return {
    from: lastSunday(year, MARCH) * MINUTES_PER_DAY + 60,
    to: lastSunday(year, OCTOBER) * MINUTES_PER_DAY + 60,
  }
}

function toUtc(local: number, zone: Zone, summer: Interval): number {
  const standard = local - zone.offset
  if (!zone.hasSummerTime) return standard
  const ahead = standard - 60
  if (ahead >= summer.from && ahead < summer.to) return ahead
  // Neither reading is right for a minute that the clocks skip.
  return standard >= summer.from && standard < summer.to ? summer.from : standard
}

/** Sorts the intervals and joins those that overlap or touch. */
function normalise(intervals: Interval[]): Interval[] {
  intervals.sort((a, b) => a.from - b.from || a.to - b.to)
  const joined: Interval[] = []
  for (const { from, to } of intervals) {
    const last = joined.at(-1)
    if (last !== undefined && from <= last.to) last.to = Math.max(last.to, to)
    else joined.push({ from, to })
  }
  return joined
}

function toUtcIntervals(locals: Interval[], zone: Zone, summer: Interval): Interval[] {
  const intervals: Interval[] = []
  for (const local of locals) {
    const from = toUtc(local.from, zone, summer)
    const to = toUtc(local.to, zone, summer)
    if (from < to) intervals.push({ from, to })
  }
  return normalise(intervals)
}

function subtract(intervals: Interval[], holes: Interval[]): Interval[] {
  const rest: Interval[] = []
  let h = 0
  for (const { from, to } of intervals) {
    let start = from
    while (h < holes.length && holes[h]!.to <= start) h++
    for (let k = h; k < holes.length && holes[k]!.from < to; k++) {
      const hole = holes[k]!
      if (start < hole.from) rest.push({ from: start, to: hole.from })
      start = hole.to
    }
    if (start < to) rest.push({ from: start, to })
  }
  return rest
}

function intersect(as: Interval[], bs: Interval[]): Interval[] {
  const common: Interval[] = []
  let a = 0
  let b = 0
  while (a < as.length && b < bs.length) {
    const from = Math.max(as[a]!.from, bs[b]!.from)
    const to = Math.min(as[a]!.to, bs[b]!.to)
    if (from < to) common.push({ from, to })
    if (as[a]!.to < bs[b]!.to) a++
    else b++
  }
  return common
}

/** Moves minutes of the day to a day. */
function onDay(day: number, { from, to }: Interval): Interval {
  return { from: day * MINUTES_PER_DAY + from, to: day * MINUTES_PER_DAY + to }
}

type Screen = {
  zone: number
  /** Opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight. */
  hours: Interval[][]
}

function drawScreen(rng: Rng): Screen {
  const zone = rng.below(ZONES.length)
  const style = rng.below(5)
  const hours = Array.from({ length: 7 }, (): Interval[] => {
    if (style === 0) return [{ from: 0, to: MINUTES_PER_DAY }]
    if (rng.below(8) === 0) return []
    const from = QUARTER * (20 + rng.below(24))
    const to = QUARTER * (72 + rng.below(36))
    if (style !== 4) return [{ from, to }]
    const lunch = QUARTER * (48 + rng.below(8))
    const back = lunch + QUARTER * (1 + rng.below(6))
    return [
      { from, to: lunch },
      { from: back, to },
    ]
  })
  return { zone, hours }
}

type Campaign = {
  firstDay: number
  /** Exclusive. */
  endDay: number
  /** Bit 0 is Monday. */
  weekdays: number
  dayparts: Interval[]
  /** It runs on every `step`th screen, from `offset` on. */
  step: number
  offset: number
}

function drawCampaign(rng: Rng, windowStart: number): Campaign {
  const first = rng.below(14)
  const days = 1 + rng.below(WINDOW_DAYS - first)
  const weekdays = 1 + rng.below(127)
  const dayparts = Array.from({ length: 1 + rng.below(2) }, () => {
    const from = QUARTER * rng.below(96)
    return { from, to: from + QUARTER * (4 + rng.below(48)) }
  })
  const step = 3 + rng.below(8)
  const firstDay = windowStart + first
  return { firstDay, endDay: firstDay + days, weekdays, dayparts, step, offset: rng.below(step) }
}

/** When the campaign may run, in UTC, for each zone. */
function planDayparts(campaign: Campaign, windowStart: number, summer: Interval): Interval[][] {
  const locals: Interval[] = []
  for (let day = campaign.firstDay; day < campaign.endDay; day++) {
    if (((campaign.weekdays >> ((day - windowStart) % 7)) & 1) === 0) continue
    for (const daypart of campaign.dayparts) locals.push(onDay(day, daypart))
  }
  return ZONES.map((zone) => toUtcIntervals(locals, zone, summer))
}

/** Local times at which the screen is closed although its opening hours say otherwise. */
function drawExceptions(rng: Rng, windowStart: number): Interval[] {
  return Array.from({ length: rng.below(4) }, () => {
    const day = windowStart + rng.below(WINDOW_DAYS)
    if (rng.below(3) === 0) return onDay(day, { from: 0, to: MINUTES_PER_DAY * (1 + rng.below(3)) })
    const from = QUARTER * rng.below(96)
    return onDay(day, { from, to: from + QUARTER * (1 + rng.below(32)) })
  })
}

function availability(screen: Screen, exceptions: Interval[], windowStart: number, summer: Interval): Interval[] {
  const zone = ZONES[screen.zone]!
  const locals: Interval[] = []
  for (let d = 0; d < WINDOW_DAYS; d++) {
    for (const period of screen.hours[d % 7]!) locals.push(onDay(windowStart + d, period))
  }
  return subtract(toUtcIntervals(locals, zone, summer), toUtcIntervals(exceptions, zone, summer))
}

const setup = new Rng(1)
const screens = Array.from({ length: SCREENS }, () => drawScreen(setup))

run((i) => {
  const rng = new Rng(i)
  const year = 2026 + rng.below(20)
  const change = lastSunday(year, rng.below(2) === 0 ? MARCH : OCTOBER)
  const windowStart = change - DAYS_BEFORE_CHANGE
  const summer = summerTime(year)
  const campaigns = Array.from({ length: CAMPAIGNS }, () => drawCampaign(rng, windowStart))
  const dayparts = campaigns.map((campaign) => planDayparts(campaign, windowStart, summer))

  const hash = new Hash()
  const totals = campaigns.map(() => 0)
  for (const [s, screen] of screens.entries()) {
    const available = availability(screen, drawExceptions(rng, windowStart), windowStart, summer)
    for (const { from, to } of available) {
      hash.add(from)
      hash.add(to)
    }
    for (const [c, { step, offset }] of campaigns.entries()) {
      if (s % step !== offset) continue
      const slots = intersect(available, dayparts[c]![screen.zone]!)
      const minutes = slots.reduce((sum, { from, to }) => sum + to - from, 0)
      hash.add(slots.length)
      hash.add(minutes)
      totals[c]! += minutes
    }
  }
  for (const total of totals) hash.add(total)
  return hash.value
})
