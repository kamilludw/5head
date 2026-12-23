import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const MINUTES_PER_DAY = 1440
const SUNDAY = 6
const MARCH = 3
const OCTOBER = 10

/** Months are counted from January of year 0, so that intervals can be added to them. */
function monthIndex(year: number, month: number): number {
  return year * 12 + month - 1
}

/** The day number of the first of the month. Years start in March here, which puts the leap day last. */
function firstOfMonth(index: number): number {
  const shifted = index - 2
  const year = Math.floor(shifted / 12)
  const monthsSinceMarch = shifted % 12
  const daysBeforeMonth = Math.floor((153 * monthsSinceMarch + 2) / 5)
  return 365 * year + Math.floor(year / 4) - Math.floor(year / 100) + Math.floor(year / 400) + daysBeforeMonth - 719_468
}

/** The month that a day is in; the inverse of `firstOfMonth`. */
function monthOf(day: number): number {
  const shifted = day + 719_468
  const era = Math.floor(shifted / 146_097)
  const dayOfEra = shifted % 146_097
  const yearOfEra = Math.floor(
    (dayOfEra - Math.floor(dayOfEra / 1460) + Math.floor(dayOfEra / 36_524) - Math.floor(dayOfEra / 146_096)) / 365,
  )
  const dayOfYear = dayOfEra - (365 * yearOfEra + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100))
  const monthsSinceMarch = Math.floor((5 * dayOfYear + 2) / 153)
  return (era * 400 + yearOfEra) * 12 + monthsSinceMarch + 2
}

/** 0 is Monday. */
function weekdayOf(day: number): number {
  return (day + 3) % 7
}

function lastWeekdayOfMonth(month: number, weekday: number): number {
  const last = firstOfMonth(month + 1) - 1
  return last - ((weekdayOf(last) - weekday + 7) % 7)
}

type Zone = { offset: number; hasSummerTime: boolean }

function isSummerTime(minute: number): boolean {
  const year = Math.floor(monthOf(Math.floor(minute / MINUTES_PER_DAY)) / 12)
  const from = lastWeekdayOfMonth(monthIndex(year, MARCH), SUNDAY) * MINUTES_PER_DAY + 60
  const to = lastWeekdayOfMonth(monthIndex(year, OCTOBER), SUNDAY) * MINUTES_PER_DAY + 60
  return from <= minute && minute < to
}

function toUtc(zone: Zone, localMinute: number): number {
  const standard = localMinute - zone.offset
  return zone.hasSummerTime && isSummerTime(standard - 60) ? standard - 60 : standard
}

type Monthly = { on: 'day'; day: number } | { on: 'weekday'; weekday: number; nth: number | 'last' }

type Pattern =
  | { kind: 'daily'; interval: number }
  /** Bit 0 of `weekdays` is Monday. */
  | { kind: 'weekly'; interval: number; weekdays: number }
  | { kind: 'monthly'; interval: number; day: Monthly }

type End = { kind: 'until'; day: number } | { kind: 'count'; count: number }

type Rule = {
  pattern: Pattern
  firstDay: number
  end: End
  excluded: Set<number>
  /** Local minutes from midnight; `to` is above 1440 if the daypart ends the next day. */
  from: number
  to: number
}

function dayInMonth(month: number, on: Monthly): number | undefined {
  const first = firstOfMonth(month)
  if (on.on === 'day') {
    const day = first + on.day - 1
    return day < firstOfMonth(month + 1) ? day : undefined
  }
  if (on.nth === 'last') return lastWeekdayOfMonth(month, on.weekday)
  return first + ((on.weekday - weekdayOf(first) + 7) % 7) + 7 * (on.nth - 1)
}

/** The days from `first` to `last` on which the pattern falls, in order. */
function matchingDays(pattern: Pattern, first: number, last: number): number[] {
  const days: number[] = []
  switch (pattern.kind) {
    case 'daily':
      for (let day = first; day <= last; day += pattern.interval) days.push(day)
      break
    case 'weekly':
      for (let monday = first - weekdayOf(first); monday <= last; monday += 7 * pattern.interval) {
        for (let weekday = 0; weekday < 7; weekday++) {
          const day = monday + weekday
          if (((pattern.weekdays >>> weekday) & 1) === 1 && day >= first && day <= last) days.push(day)
        }
      }
      break
    case 'monthly':
      for (let month = monthOf(first); firstOfMonth(month) <= last; month += pattern.interval) {
        const day = dayInMonth(month, pattern.day)
        if (day !== undefined && day >= first && day <= last) days.push(day)
      }
      break
  }
  return days
}

function occurrences(rule: Rule, lastDay: number): number[] {
  const { end } = rule
  const days =
    end.kind === 'until'
      ? matchingDays(rule.pattern, rule.firstDay, Math.min(end.day, lastDay))
      : matchingDays(rule.pattern, rule.firstDay, lastDay).slice(0, end.count)
  return days.filter((day) => !rule.excluded.has(day))
}

function drawPattern(rng: Rng): Pattern {
  switch (rng.below(4)) {
    case 0:
      return { kind: 'daily', interval: 1 + rng.below(3) }
    case 1:
      return { kind: 'weekly', interval: 1 + rng.below(3), weekdays: 1 + rng.below(127) }
    case 2:
      return { kind: 'monthly', interval: 1 + rng.below(2), day: { on: 'day', day: 1 + rng.below(31) } }
    default: {
      const interval = 1 + rng.below(2)
      const weekday = rng.below(7)
      const nth = rng.below(5)
      return { kind: 'monthly', interval, day: { on: 'weekday', weekday, nth: nth === 0 ? 'last' : nth } }
    }
  }
}

function drawRule(rng: Rng, newYear: number): Rule {
  const pattern = drawPattern(rng)
  const firstDay = newYear + rng.below(120)
  const end: End =
    rng.below(2) === 0 ? { kind: 'until', day: firstDay + rng.below(365) } : { kind: 'count', count: 1 + rng.below(200) }
  const excluded = new Set<number>()
  for (let n = rng.below(12); n > 0; n--) excluded.add(firstDay + rng.below(200))
  const from = 15 * rng.below(96)
  return { pattern, firstDay, end, excluded, from, to: from + 15 * (1 + rng.below(40)) }
}

function drawZone(rng: Rng): Zone {
  return { offset: 30 * (rng.below(49) - 22), hasSummerTime: rng.below(3) !== 0 }
}

type Node = { due: number; bucket: number; previous: number; next: number }

const NONE = -1
const LEVEL_BITS = 6
const LEVEL_SIZE = 1 << LEVEL_BITS
const LEVELS = 4

/** Holds timers by id, from 0. Minutes are counted from the wheel's start. */
class TimerWheel {
  now = 0
  private readonly nodes: Node[]
  /** First timer of each bucket, level by level. */
  private readonly heads = new Int32Array(LEVELS * LEVEL_SIZE).fill(NONE)

  constructor(count: number) {
    this.nodes = Array.from({ length: count }, () => ({ due: 0, bucket: NONE, previous: NONE, next: NONE }))
  }

  /** The timer must not be scheduled yet. One that is overdue fires in the next minute. */
  schedule(id: number, due: number): void {
    this.nodes[id]!.due = Math.max(due, this.now + 1)
    this.link(id)
  }

  /** The timer must be scheduled. */
  unschedule(id: number): void {
    const node = this.nodes[id]!
    if (node.previous === NONE) this.heads[node.bucket] = node.next
    else this.nodes[node.previous]!.next = node.next
    if (node.next !== NONE) this.nodes[node.next]!.previous = node.previous
    node.bucket = NONE
  }

  /** Moves on by a minute and returns the timers that are due, in order. Call `take` before firing each. */
  tick(): number[] {
    this.now++
    for (let level = 1; level < LEVELS && this.now % (1 << (level * LEVEL_BITS)) === 0; level++) this.cascade(level)
    return this.idsIn(this.now % LEVEL_SIZE).sort((a, b) => a - b)
  }

  /** Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it. */
  take(id: number): boolean {
    if (this.nodes[id]!.bucket !== this.now % LEVEL_SIZE) return false
    this.unschedule(id)
    return true
  }

  /** Spreads the current bucket of a level over the levels below. */
  private cascade(level: number): void {
    const bucket = level * LEVEL_SIZE + ((this.now >>> (level * LEVEL_BITS)) % LEVEL_SIZE)
    const ids = this.idsIn(bucket)
    this.heads[bucket] = NONE
    for (const id of ids) this.link(id)
  }

  private idsIn(bucket: number): number[] {
    const ids: number[] = []
    for (let id = this.heads[bucket]!; id !== NONE; id = this.nodes[id]!.next) ids.push(id)
    return ids
  }

  private link(id: number): void {
    const node = this.nodes[id]!
    const wait = node.due - this.now
    let level = 0
    while (wait >= 1 << ((level + 1) * LEVEL_BITS)) level++
    node.bucket = level * LEVEL_SIZE + ((node.due >>> (level * LEVEL_BITS)) % LEVEL_SIZE)
    node.previous = NONE
    node.next = this.heads[node.bucket]!
    if (node.next !== NONE) this.nodes[node.next]!.previous = id
    this.heads[node.bucket] = id
  }
}

type Play = { rule: number; state: 'waiting' | 'live' | 'ended' | 'cancelled'; start: number; end: number }

const RULES = 300
const ZONES_PER_RULE = 8
const DAYS_BEFORE = 2
const WHEEL_DAYS = 370

/** Every occurrence of `RULES` random rules, in minutes from `DAYS_BEFORE` days before the year. */
function planPlays(rng: Rng, year: number): Play[] {
  const newYear = firstOfMonth(monthIndex(year, 1))
  const lastDay = firstOfMonth(monthIndex(year + 1, 1)) - 1
  const epoch = (newYear - DAYS_BEFORE) * MINUTES_PER_DAY
  const plays: Play[] = []
  for (let rule = 0; rule < RULES; rule++) {
    const drawn = drawRule(rng, newYear)
    const days = occurrences(drawn, lastDay)
    for (let n = 0; n < ZONES_PER_RULE; n++) {
      const zone = drawZone(rng)
      for (const day of days) {
        const midnight = day * MINUTES_PER_DAY
        const start = toUtc(zone, midnight + drawn.from) - epoch
        const end = toUtc(zone, midnight + drawn.to) - epoch
        plays.push({ rule, state: 'waiting', start, end })
      }
    }
  }
  return plays
}

/** Starts and ends plays as the wheel's timers fire; a play's timer has the play's index as id. */
class Playout {
  readonly wheel: TimerWheel
  readonly live = new Array<number>(RULES).fill(0)
  cancelled = 0
  postponed = 0
  private readonly plays: Play[]

  constructor(plays: Play[]) {
    this.plays = plays
    this.wheel = new TimerWheel(plays.length)
    for (const [id, play] of plays.entries()) this.wheel.schedule(id, play.start)
  }

  /** Starts or ends the play; true if it started. */
  fire(id: number): boolean {
    const play = this.plays[id]!
    if (play.state === 'live') {
      play.state = 'ended'
      this.live[play.rule]!--
      return false
    }
    play.state = 'live'
    this.live[play.rule]!++
    this.wheel.schedule(id, play.end)
    return true
  }

  cancel(id: number): void {
    const play = this.plays[id]!
    if (play.state === 'ended' || play.state === 'cancelled') return
    if (play.state === 'live') this.live[play.rule]!--
    play.state = 'cancelled'
    this.wheel.unschedule(id)
    this.cancelled++
  }

  postpone(id: number, minutes: number): void {
    const play = this.plays[id]!
    if (play.state !== 'waiting') return
    play.start += minutes
    play.end += minutes
    this.wheel.unschedule(id)
    this.wheel.schedule(id, play.start)
    this.postponed++
  }
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  const plays = planPlays(rng, 2026 + rng.below(4))
  const playout = new Playout(plays)
  const { wheel } = playout
  for (let minute = 0; minute < WHEEL_DAYS * MINUTES_PER_DAY; minute++) {
    for (const id of wheel.tick()) {
      if (!wheel.take(id)) continue
      const started = playout.fire(id)
      hash.add(wheel.now)
      hash.add(id)
      hash.add(playout.live[plays[id]!.rule]!)
      if (!started) continue
      const action = rng.below(16)
      if (action === 0) playout.cancel(rng.below(plays.length))
      else if (action === 1) playout.postpone(rng.below(plays.length), 1 + rng.below(4320))
    }
  }
  for (const n of [plays.length, playout.cancelled, playout.postponed]) hash.add(n)
  return hash.value
})
