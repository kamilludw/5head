import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const EXPRESSIONS = 6_000
const INSTANTS = 6
const FIRES = 5
const LAST_INSTANT = 60_000_000
const SEARCH_YEARS = 10
const MINUTES_PER_DAY = 1440
const DAMAGE = '?x-/,*9 '

type Field = { min: number; max: number; names: string[] }

const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
const WEEKDAYS = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT']
const FIELDS: Field[] = [
  { min: 0, max: 59, names: [] },
  { min: 0, max: 23, names: [] },
  { min: 1, max: 31, names: [] },
  { min: 1, max: 12, names: MONTHS },
  { min: 0, max: 7, names: WEEKDAYS },
]

/** The day number of a date. Years start in March here, which puts the leap day last. */
function daysFromCivil(year: number, month: number, day: number): number {
  const y = month > 2 ? year : year - 1
  const monthsSinceMarch = (month + 9) % 12
  const leapDays = Math.floor(y / 4) - Math.floor(y / 100) + Math.floor(y / 400)
  return 365 * y + leapDays + Math.floor((153 * monthsSinceMarch + 2) / 5) + day - 1 - 719_468
}

/** The inverse of `daysFromCivil`, for days from 1970 on. */
function civilFromDays(dayNumber: number): { year: number; month: number; day: number } {
  const shifted = dayNumber + 719_468
  const era = Math.floor(shifted / 146_097)
  const dayOfEra = shifted % 146_097
  const leapDays = Math.floor(dayOfEra / 1460) - Math.floor(dayOfEra / 36_524) + Math.floor(dayOfEra / 146_096)
  const yearOfEra = Math.floor((dayOfEra - leapDays) / 365)
  const dayOfYear = dayOfEra - (365 * yearOfEra + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100))
  const monthsSinceMarch = Math.floor((5 * dayOfYear + 2) / 153)
  const month = monthsSinceMarch < 10 ? monthsSinceMarch + 3 : monthsSinceMarch - 9
  return {
    year: era * 400 + yearOfEra + (month <= 2 ? 1 : 0),
    month,
    day: dayOfYear - Math.floor((153 * monthsSinceMarch + 2) / 5) + 1,
  }
}

function daysInMonth(year: number, month: number): number {
  if (month === 2) return year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0) ? 29 : 28
  return month === 4 || month === 6 || month === 9 || month === 11 ? 30 : 31
}

const ERROR_KINDS = ['fieldCount', 'badValue', 'outOfRange', 'reversedRange', 'badStep'] as const
type ErrorKind = (typeof ERROR_KINDS)[number]

class CronError extends Error {
  readonly kind: ErrorKind
  readonly field: number

  constructor(kind: ErrorKind, field: number) {
    super(`${kind} in field ${field}`)
    this.kind = kind
    this.field = field
  }
}

/** The values of each field, ascending. */
type Schedule = {
  minutes: number[]
  hours: number[]
  days: number[]
  months: number[]
  /** 0 is Sunday. */
  weekdays: number[]
  /** Whether a matching day of the month or a matching weekday is enough. */
  eitherDay: boolean
}

function parseNumber(text: string): number | undefined {
  return /^[0-9]+$/.test(text) ? Number(text) : undefined
}

/** Splits at the first separator; the second part is undefined without one. */
function cut(text: string, separator: string): [string, string | undefined] {
  const at = text.indexOf(separator)
  return at < 0 ? [text, undefined] : [text.slice(0, at), text.slice(at + 1)]
}

function parseValue(text: string, index: number): number {
  const { min, max, names } = FIELDS[index]!
  let value = parseNumber(text)
  if (value === undefined) {
    const name = names.indexOf(text.toUpperCase())
    if (name < 0) throw new CronError('badValue', index)
    value = min + name
  }
  if (value < min || value > max) throw new CronError('outOfRange', index)
  return value
}

function parseItem(text: string, index: number): { from: number; to: number; step: number } {
  const [range, stepText] = cut(text, '/')
  let { min: from, max: to } = FIELDS[index]!
  if (range !== '*') {
    const [first, last] = cut(range, '-')
    from = parseValue(first, index)
    if (last !== undefined) to = parseValue(last, index)
    else if (stepText === undefined) to = from
    if (from > to) throw new CronError('reversedRange', index)
  }
  const step = stepText === undefined ? 1 : parseNumber(stepText)
  if (step === undefined || step === 0) throw new CronError('badStep', index)
  return { from, to, step }
}

function parseField(text: string, index: number): number[] {
  const allowed = new Array<boolean>(FIELDS[index]!.max + 1).fill(false)
  for (const item of text.split(',')) {
    const { from, to, step } = parseItem(item, index)
    for (let value = from; value <= to; value += step) allowed[value] = true
  }
  const values: number[] = []
  for (const [value, isAllowed] of allowed.entries()) if (isAllowed) values.push(value)
  return values
}

/** Sunday is both 0 and 7 in an expression, and 0 from here on. */
function foldSunday(weekdays: number[]): number[] {
  if (weekdays.at(-1) !== 7) return weekdays
  const rest = weekdays.slice(0, -1)
  return rest[0] === 0 ? rest : [0, ...rest]
}

function parseCron(expression: string): Schedule {
  const texts = expression.split(' ')
  if (texts.length !== FIELDS.length) throw new CronError('fieldCount', 0)
  const [minutes, hours, days, months, weekdays] = texts.map(parseField)
  return {
    minutes: minutes!,
    hours: hours!,
    days: days!,
    months: months!,
    weekdays: foldSunday(weekdays!),
    eitherDay: !texts[2]!.startsWith('*') && !texts[4]!.startsWith('*'),
  }
}

/** The first matching minute of the day that is not before `from`. */
function nextTime({ hours, minutes }: Schedule, from: number): number | undefined {
  const hour = Math.floor(from / 60)
  if (hours.includes(hour)) {
    const minute = minutes.find((m) => m >= from % 60)
    if (minute !== undefined) return hour * 60 + minute
  }
  const later = hours.find((h) => h > hour)
  return later === undefined ? undefined : later * 60 + minutes[0]!
}

/** The first matching day that is not before `from`. */
function nextDay({ months, days, weekdays, eitherDay }: Schedule, from: number): number | undefined {
  let { year, month, day } = civilFromDays(from)
  const lastYear = year + SEARCH_YEARS
  while (year <= lastYear) {
    if (months.includes(month)) {
      const beforeMonth = daysFromCivil(year, month, 1) - 1
      const length = daysInMonth(year, month)
      for (; day <= length; day++) {
        const inDays = days.includes(day)
        // 1970-01-01 was a Thursday.
        const inWeekdays = weekdays.includes((beforeMonth + day + 4) % 7)
        if (eitherDay ? inDays || inWeekdays : inDays && inWeekdays) return beforeMonth + day
      }
    }
    day = 1
    month++
    if (month > 12) {
      month = 1
      year++
    }
  }
  return undefined
}

function nextFire(schedule: Schedule, after: number): number | undefined {
  const start = after + 1
  const today = Math.floor(start / MINUTES_PER_DAY)
  const time = nextTime(schedule, start % MINUTES_PER_DAY)
  const day = nextDay(schedule, time === undefined ? today + 1 : today)
  if (day === undefined) return undefined
  if (day === today && time !== undefined) return day * MINUTES_PER_DAY + time
  return day * MINUTES_PER_DAY + schedule.hours[0]! * 60 + schedule.minutes[0]!
}

function drawField(rng: Rng, { min, max, names }: Field): string {
  const kind = rng.below(8)
  const named = rng.below(2) === 0
  const drawValue = () => min + rng.below(max - min + 1)
  const write = (value: number) => (named ? names[value - min] : undefined) ?? String(value)
  if (kind < 3) return '*'
  if (kind === 3) return `*/${2 + rng.below(14)}`
  if (kind === 4) return `${write(drawValue())}/${2 + rng.below(6)}`
  const items = Array.from({ length: 1 + rng.below(3) }, () => {
    const shape = rng.below(4)
    const a = drawValue()
    if (shape < 2) return write(a)
    const b = drawValue()
    const range = `${write(Math.min(a, b))}-${write(Math.max(a, b))}`
    return shape === 2 ? range : `${range}/${2 + rng.below(6)}`
  })
  return items.join(',')
}

function drawExpression(rng: Rng): string {
  let text = FIELDS.map((field) => drawField(rng, field)).join(' ')
  if (rng.below(4) === 0) text = text.toLowerCase()
  if (rng.below(12) === 0) {
    const at = rng.below(text.length)
    text = text.slice(0, at) + DAMAGE[rng.below(DAMAGE.length)]! + text.slice(at + 1)
  }
  return text
}

function hashFires(hash: Hash, rng: Rng, schedule: Schedule): void {
  for (let n = 0; n < INSTANTS; n++) {
    let minute: number | undefined = rng.below(LAST_INSTANT)
    for (let fire = 0; fire < FIRES && minute !== undefined; fire++) {
      minute = nextFire(schedule, minute)
      hash.add(minute ?? 0)
    }
  }
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < EXPRESSIONS; n++) {
    const expression = drawExpression(rng)
    try {
      hashFires(hash, rng, parseCron(expression))
    } catch (error) {
      if (!(error instanceof CronError)) throw error
      hash.add(ERROR_KINDS.indexOf(error.kind))
      hash.add(error.field)
    }
  }
  return hash.value
})
