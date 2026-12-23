import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'

const LINES = 100_000
const LINES_PER_ROUND = 80_000
const LOGGED = 20
const UNKNOWN_VENUES = ['kiosk', 'library', 'museum', 'harbour']

const FIELDS = ['code', 'size', 'hours', 'floor', 'position', 'venue'] as const
type Field = (typeof FIELDS)[number]

type Size = { width: number; height: number }
/** Minutes after midnight. */
type Hours = { opens: number; closes: number }
/** In 1/10,000 degree. */
type Position = { latitude: number; longitude: number }
type ScreenRecord = { id: number; size: Size; hours: Hours; floorCents: number; position: Position; venue: number }

/** What is wrong with a value; which field it belongs to is known one level up. */
class ValueError extends Error {}

class MissingError extends ValueError {
  override readonly name = 'MissingError'

  constructor() {
    super('missing')
  }
}

class MalformedError extends ValueError {
  override readonly name = 'MalformedError'
  readonly text: string

  constructor(text: string) {
    super(`cannot read "${text}"`)
    this.text = text
  }
}

class OutOfRangeError extends ValueError {
  override readonly name = 'OutOfRangeError'
  readonly value: number

  constructor(value: number, min: number, max: number) {
    super(`${value} is not between ${min} and ${max}`)
    this.value = value
  }
}

class UnknownError extends ValueError {
  override readonly name = 'UnknownError'
  readonly text: string

  constructor(text: string) {
    super(`unknown name "${text}"`)
    this.text = text
  }
}

class FieldError extends Error {
  override readonly name = 'FieldError'
  readonly field: Field
  override readonly cause: ValueError

  constructor(field: Field, cause: ValueError) {
    super(`${field}: ${cause.message}`)
    this.field = field
    this.cause = cause
  }
}

function required(text: string | undefined): string {
  if (text === undefined || text === '') throw new MissingError()
  return text
}

function within(value: number, min: number, max: number): number {
  if (value < min || value > max) throw new OutOfRangeError(value, min, max)
  return value
}

function cut(text: string, separator: string): [string, string] {
  const at = text.indexOf(separator)
  if (at === -1) throw new MalformedError(text)
  return [text.slice(0, at), text.slice(at + 1)]
}

function parseDigits(text: string): number {
  if (text.length === 0 || text.length > 9) throw new MalformedError(text)
  let value = 0
  for (let i = 0; i < text.length; i++) {
    const digit = text.charCodeAt(i) - 48
    if (digit < 0 || digit > 9) throw new MalformedError(text)
    value = value * 10 + digit
  }
  return value
}

/** The value in units of the last decimal: `one` is 10 to the power of `decimals`. */
function parseDecimal(text: string, decimals: number, one: number): number {
  const negative = text.startsWith('-')
  const [whole, fraction] = cut(negative ? text.slice(1) : text, '.')
  if (fraction.length !== decimals) throw new MalformedError(text)
  const value = parseDigits(whole) * one + parseDigits(fraction)
  return negative ? -value : value
}

function parseCode(text: string): number {
  if (!text.startsWith('SCR-')) throw new MalformedError(text)
  return within(parseDigits(text.slice(4)), 1, 999_999)
}

function parseDimension(text: string): number {
  return within(parseDigits(text), 1, 16_384)
}

function parseSize(text: string): Size {
  const [width, height] = cut(text, 'x')
  return { width: parseDimension(width), height: parseDimension(height) }
}

function parsePart(text: string, max: number): number {
  return within(parseDigits(text), 0, max)
}

function parseTime(text: string): number {
  const [hour, minute] = cut(text, ':')
  return parsePart(hour, 24) * 60 + parsePart(minute, 59)
}

function parseHours(text: string): Hours {
  const [from, to] = cut(text, '-')
  const opens = parseTime(from)
  return { opens, closes: within(parseTime(to), opens + 1, 1440) }
}

function parseMoney(text: string): number {
  return within(parseDecimal(text, 2, 100), 1, 100_000)
}

function parseDegrees(text: string, max: number): number {
  return within(parseDecimal(text, 4, 10_000), -max * 10_000, max * 10_000)
}

function parsePosition(text: string): Position {
  const [latitude, longitude] = cut(text, ',')
  return { latitude: parseDegrees(latitude, 90), longitude: parseDegrees(longitude, 180) }
}

function parseVenue(text: string): number {
  const venue = VENUES.indexOf(text)
  if (venue === -1) throw new UnknownError(text)
  return venue
}

function parseField<T>(field: Field, text: string | undefined, parse: (text: string) => T): T {
  try {
    return parse(required(text))
  } catch (error) {
    if (error instanceof ValueError) throw new FieldError(field, error)
    throw error
  }
}

function parseRecord(line: string): ScreenRecord {
  const [code, size, hours, floor, position, venue] = line.split(';')
  return {
    id: parseField('code', code, parseCode),
    size: parseField('size', size, parseSize),
    hours: parseField('hours', hours, parseHours),
    floorCents: parseField('floor', floor, parseMoney),
    position: parseField('position', position, parsePosition),
    venue: parseField('venue', venue, parseVenue),
  }
}

function twoDigits(n: number): string {
  return String(n).padStart(2, '0')
}

function formatDegrees(degrees: number): string {
  const scaled = Math.floor(degrees * 10_000 + 0.5)
  const size = Math.abs(scaled)
  return `${scaled < 0 ? '-' : ''}${Math.floor(size / 10_000)}.${String(size % 10_000).padStart(4, '0')}`
}

function writeLine(screen: Screen, rng: Rng): string {
  const { width, height, openHour, closeHour, floorCents } = screen
  const opens = `${twoDigits(openHour)}:${twoDigits(15 * rng.below(4))}`
  const closes = `${twoDigits(closeHour)}:00`
  const longitude = formatDegrees(screen.lon)
  const fields = [
    screen.code,
    `${width}x${height}`,
    `${opens}-${closes}`,
    `${Math.floor(floorCents / 100)}.${twoDigits(floorCents % 100)}`,
    `${formatDegrees(screen.lat)},${longitude}`,
    screen.venue,
  ]
  if (rng.below(10) >= 3) return fields.join(';')

  switch (rng.below(11)) {
    case 0:
      fields.length = 1 + rng.below(5)
      break
    case 1:
      fields[rng.below(6)] = ''
      break
    case 2:
    case 3:
    case 4: {
      const field = rng.below(6)
      const text = fields[field]!
      const at = rng.below(text.length)
      fields[field] = `${text.slice(0, at)}#${text.slice(at + 1)}`
      break
    }
    case 5:
      fields[1] = `${20_000 + rng.below(10_000)}x${height}`
      break
    case 6:
      fields[2] = `${25 + rng.below(75)}:00-${closes}`
      break
    case 7:
      fields[2] = `${opens}-00:00`
      break
    case 8: {
      const whole = 90 + rng.below(10)
      fields[4] = `${whole}.${String(1 + rng.below(9999)).padStart(4, '0')},${longitude}`
      break
    }
    case 9:
      fields[5] = UNKNOWN_VENUES[rng.below(4)]!
      break
    default:
      fields[3] = '0.00'
  }
  return fields.join(';')
}

function hashRecord(hash: Hash, { id, size, hours, floorCents, position, venue }: ScreenRecord): void {
  hash.add(id)
  hash.add(size.width)
  hash.add(size.height)
  hash.add(hours.opens)
  hash.add(hours.closes)
  hash.add(floorCents)
  hash.add(position.latitude)
  hash.add(position.longitude)
  hash.add(venue)
}

const KINDS = 4

/** Hashes what the error carries and returns the number of its kind. */
function hashCause(hash: Hash, cause: ValueError): number {
  if (cause instanceof MissingError) {
    hash.add(0)
    return 0
  }
  if (cause instanceof MalformedError) {
    hash.add(1)
    hash.addString(cause.text)
    return 1
  }
  if (cause instanceof OutOfRangeError) {
    hash.add(2)
    hash.add(cause.value)
    return 2
  }
  if (cause instanceof UnknownError) {
    hash.add(3)
    hash.addString(cause.text)
    return 3
  }
  throw cause
}

const setup = new Rng(10)
const lines = makePool(LINES, 9).map((screen) => writeLine(screen, setup))

run((i) => {
  const start = new Rng(i).below(LINES)
  const hash = new Hash()
  const counts = new Array<number>(KINDS * FIELDS.length).fill(0)
  let logged = 0
  for (let n = 0; n < LINES_PER_ROUND; n++) {
    try {
      hashRecord(hash, parseRecord(lines[(start + n) % LINES]!))
    } catch (error) {
      if (!(error instanceof FieldError)) throw error
      const field = FIELDS.indexOf(error.field)
      const kind = hashCause(hash, error.cause)
      hash.add(field)
      counts[kind * FIELDS.length + field]!++
      if (logged < LOGGED) {
        hash.addString(`line ${n}: ${error.message}`)
        logged++
      }
    }
  }
  for (const count of counts) hash.add(count)
  return hash.value
})
