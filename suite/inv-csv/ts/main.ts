import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, TAGS, VENUES, makePool } from '../../lib/ts/pool.ts'

const Column = {
  code: 0,
  name: 1,
  country: 2,
  city: 3,
  lat: 4,
  lon: 5,
  venue: 6,
  size: 7,
  floor: 8,
  impressions: 9,
  hours: 10,
  tags: 11,
} as const
type Column = (typeof Column)[keyof typeof Column]
const COLUMN_COUNT = 12

type Frame = {
  code: string
  name: string
  country: string
  city: string
  lat: number
  lon: number
  venue: string
  width: number
  height: number
  floorCents: number
  weeklyImpressions: number
  openHour: number
  closeHour: number
  tags: string[]
}

type RowError =
  | { kind: 'columns'; line: number; found: number }
  | { kind: 'malformed'; line: number }
  | { kind: 'missing'; line: number; column: Column }
  | { kind: 'invalid'; line: number; column: Column; text: string }
  | { kind: 'duplicate'; line: number; code: string; firstLine: number }

// --- Parsing

type Row = { line: number; cells: string[]; malformed: boolean }
type State = 'start' | 'bare' | 'quoted' | 'closed'

const NEWLINE = 10
const QUOTE = 34
const COMMA = 44

function isSpace(char: number): boolean {
  return char === 32 || char === 9 || char === 13
}

class Reader {
  private readonly text: string
  private pos = 0
  private line = 1

  constructor(text: string) {
    this.text = text
  }

  /** The next row that is not blank. */
  next(): Row | undefined {
    while (this.pos < this.text.length) {
      const row = this.readRow()
      if (row.cells.length > 1 || row.cells[0]!.trim() !== '') return row
    }
    return undefined
  }

  private readRow(): Row {
    const { text } = this
    const row: Row = { line: this.line, cells: [], malformed: false }
    let state: State = 'start'
    let unescaped = ''
    let from = this.pos
    let closedAt = 0
    let pos = this.pos
    for (; pos < text.length; pos++) {
      const char = text.charCodeAt(pos)
      if (char === NEWLINE) this.line++

      if (state === 'quoted') {
        if (char === QUOTE) {
          state = 'closed'
          closedAt = pos
        }
      } else if (char === COMMA || char === NEWLINE) {
        row.cells.push(unescaped + text.slice(from, state === 'closed' ? closedAt : pos))
        if (char === NEWLINE) {
          this.pos = pos + 1
          return row
        }
        state = 'start'
        unescaped = ''
        from = pos + 1
      } else if (state === 'start') {
        if (char === QUOTE) {
          state = 'quoted'
          from = pos + 1
        } else if (!isSpace(char)) {
          state = 'bare'
        }
      } else if (state === 'closed') {
        if (char === QUOTE && closedAt === pos - 1) {
          unescaped += text.slice(from, pos)
          state = 'quoted'
          from = pos + 1
        } else if (!isSpace(char)) {
          row.malformed = true
        }
      }
    }
    row.cells.push(unescaped + text.slice(from, state === 'closed' ? closedAt : pos))
    row.malformed ||= state === 'quoted'
    this.pos = pos
    return row
  }
}

// --- Validation. A parse function gets a trimmed, non-empty cell and returns undefined if it is invalid.

const COUNTRY_SET = new Set(COUNTRIES)
const VENUE_SET = new Set(VENUES)
const TAG_SET = new Set(TAGS)

function isDigit(char: number): boolean {
  return char >= 48 && char <= 57
}

function parseCode(cell: string): string | undefined {
  const code = cell.toUpperCase()
  if (code.length !== 10 || !code.startsWith('SCR-')) return undefined
  for (let i = 4; i < 10; i++) if (!isDigit(code.charCodeAt(i))) return undefined
  return code
}

function parseText(cell: string): string {
  return cell
    .replaceAll('\n', ' ')
    .split(' ')
    .filter((word) => word !== '')
    .join(' ')
}

function parseCountry(cell: string): string | undefined {
  const upper = cell.toUpperCase()
  const country = upper === 'UK' ? 'GB' : upper
  return COUNTRY_SET.has(country) ? country : undefined
}

function parseVenue(cell: string): string | undefined {
  const venue = cell.toLowerCase().replaceAll(' ', '_').replaceAll('-', '_')
  return VENUE_SET.has(venue) ? venue : undefined
}

function parseDecimal(cell: string): number | undefined {
  const text = cell.replace(',', '.')
  let digits = 0
  let points = 0
  for (let i = text.startsWith('-') ? 1 : 0; i < text.length; i++) {
    const char = text.charCodeAt(i)
    if (isDigit(char)) digits++
    else if (char === 46) points++
    else return undefined
  }
  return digits > 0 && points <= 1 ? Number(text) : undefined
}

function parseDegrees(cell: string, limit: number): number | undefined {
  const degrees = parseDecimal(cell)
  return degrees !== undefined && Math.abs(degrees) <= limit ? degrees : undefined
}

function parseCents(cell: string): number | undefined {
  const amount = parseDecimal(cell)
  return amount !== undefined && amount > 0 ? Math.floor(amount * 100 + 0.5) : undefined
}

function parseCount(cell: string): number | undefined {
  let count = 0
  let digits = 0
  for (let i = 0; i < cell.length; i++) {
    const char = cell.charCodeAt(i)
    if (isDigit(char)) {
      count = count * 10 + (char - 48)
      digits++
    } else if (char !== 32 && char !== COMMA && char !== 39) {
      return undefined
    }
  }
  return digits >= 1 && digits <= 9 ? count : undefined
}

function parseSize(cell: string): [width: number, height: number] | undefined {
  const sides = cell.toLowerCase().split('x')
  if (sides.length !== 2) return undefined
  const width = parseCount(sides[0]!)
  const height = parseCount(sides[1]!)
  return width === undefined || height === undefined ? undefined : [width, height]
}

function parseHour(text: string): number | undefined {
  return parseCount(text.endsWith(':00') ? text.slice(0, -3) : text)
}

function parseHours(cell: string): [open: number, close: number] | undefined {
  if (cell === '24h') return [0, 24]
  const ends = cell.split('-')
  if (ends.length !== 2) return undefined
  const open = parseHour(ends[0]!)
  const close = parseHour(ends[1]!)
  return open === undefined || close === undefined || open >= close || close > 24 ? undefined : [open, close]
}

function parseTags(cell: string): string[] | undefined {
  const tags: string[] = []
  for (const part of cell.split('|')) {
    const tag = part.trim().toLowerCase()
    if (tag === '' || tags.includes(tag)) continue
    if (!TAG_SET.has(tag)) return undefined
    tags.push(tag)
  }
  return tags.sort()
}

function read<T>(row: Row, column: Column, errors: RowError[], parse: (cell: string) => T | undefined): T | undefined {
  const text = row.cells[column]!.trim()
  if (text === '') {
    errors.push({ kind: 'missing', line: row.line, column })
    return undefined
  }
  const value = parse(text)
  if (value === undefined) errors.push({ kind: 'invalid', line: row.line, column, text })
  return value
}

/** Undefined if the row is faulty; then `errors` has the reasons. */
function normalise(row: Row, errors: RowError[]): Frame | undefined {
  if (row.malformed) {
    errors.push({ kind: 'malformed', line: row.line })
    return undefined
  }
  if (row.cells.length !== COLUMN_COUNT) {
    errors.push({ kind: 'columns', line: row.line, found: row.cells.length })
    return undefined
  }
  const code = read(row, Column.code, errors, parseCode)
  const name = read(row, Column.name, errors, parseText)
  const country = read(row, Column.country, errors, parseCountry)
  const city = read(row, Column.city, errors, parseText)
  const lat = read(row, Column.lat, errors, (cell) => parseDegrees(cell, 90))
  const lon = read(row, Column.lon, errors, (cell) => parseDegrees(cell, 180))
  const venue = read(row, Column.venue, errors, parseVenue)
  const size = read(row, Column.size, errors, parseSize)
  const floorCents = read(row, Column.floor, errors, parseCents)
  const weeklyImpressions = read(row, Column.impressions, errors, parseCount)
  const hours = read(row, Column.hours, errors, parseHours)
  const tags = row.cells[Column.tags]!.trim() === '' ? [] : read(row, Column.tags, errors, parseTags)
  if (
    code === undefined ||
    name === undefined ||
    country === undefined ||
    city === undefined ||
    lat === undefined ||
    lon === undefined ||
    venue === undefined ||
    size === undefined ||
    floorCents === undefined ||
    weeklyImpressions === undefined ||
    hours === undefined ||
    tags === undefined
  ) {
    return undefined
  }
  const [width, height] = size
  const [openHour, closeHour] = hours
  return { code, name, country, city, lat, lon, venue, width, height, floorCents, weeklyImpressions, openHour, closeHour, tags }
}

function ingest(text: string): { frames: Frame[]; errors: RowError[] } {
  const reader = new Reader(text)
  const frames: Frame[] = []
  const errors: RowError[] = []
  const lineOf = new Map<string, number>()
  for (let row = reader.next(); row !== undefined; row = reader.next()) {
    const frame = normalise(row, errors)
    if (frame === undefined) continue
    const firstLine = lineOf.get(frame.code)
    if (firstLine !== undefined) {
      errors.push({ kind: 'duplicate', line: row.line, code: frame.code, firstLine })
      continue
    }
    lineOf.set(frame.code, row.line)
    frames.push(frame)
  }
  return { frames, errors }
}

// --- The feed

/** By column. */
const INVALID = ['SCR-12A4', ' ', 'XX', ' ', '91.5', 'n/a', 'billboard', '1080*1920', '-1.50', '12k', '22:00-06:00', 'food|disco']

/** `units` as a decimal number with that many places. */
function decimal(units: number, places: number, point: string): string {
  const digits = String(Math.abs(units)).padStart(places + 1, '0')
  return `${units < 0 ? '-' : ''}${digits.slice(0, -places)}${point}${digits.slice(-places)}`
}

function thousands(n: number, separator: string): string {
  return n < 1000 ? String(n) : `${Math.floor(n / 1000)}${separator}${String(n % 1000).padStart(3, '0')}`
}

function messyName(s: Screen, style: number): string {
  if (style < 2) return `${s.name}, "The ${s.city}" side`
  if (style === 2) return `${s.name}   rear`
  if (style === 3) return `${s.name}\nLevel 2`
  return s.name
}

function messyVenue(venue: string, style: number): string {
  if (style === 0) return venue.toUpperCase()
  if (style === 1) return venue.replaceAll('_', ' ')
  if (style === 2) return venue.replaceAll('_', '-')
  return venue
}

function messyHours(open: number, close: number, short: boolean): string {
  if (!short) return `${String(open).padStart(2, '0')}:00-${close}:00`
  return open === 0 ? '24h' : `${open}-${close}`
}

function writeValues(s: Screen, rng: Rng): string[] {
  const lower = rng.below(10) === 0
  const point = rng.below(3) === 0 ? ',' : '.'
  const country = s.country === 'GB' ? 'UK' : s.country
  return [
    lower ? s.code.toLowerCase() : s.code,
    messyName(s, rng.below(20)),
    lower ? country.toLowerCase() : country,
    s.city,
    decimal(Math.floor(s.lat * 1e6 + 0.5), 6, point),
    decimal(Math.floor(s.lon * 1e6 + 0.5), 6, point),
    messyVenue(s.venue, rng.below(4)),
    `${s.width}${rng.below(2) === 0 ? 'x' : ' X '}${s.height}`,
    decimal(s.floorCents, 2, point),
    thousands(s.weeklyImpressions, ['', ',', ' ', "'"][rng.below(4)]!),
    messyHours(s.openHour, s.closeHour, rng.below(2) === 0),
    s.tags.join(rng.below(2) === 0 ? '|' : ' | '),
  ]
}

function writeCell(value: string, column: number, rng: Rng): string {
  const fault = rng.below(300)
  if (fault === 0) return ''
  let cell = fault === 1 ? INVALID[column]! : value
  const style = rng.below(20)
  if (style < 2 || cell.includes(',') || cell.includes('"') || cell.includes('\n')) cell = `"${cell.replaceAll('"', '""')}"`
  return style === 1 || style === 2 ? `  ${cell} ` : cell
}

function writeRow(s: Screen, rng: Rng): string {
  const cells = writeValues(s, rng).map((value, column) => writeCell(value, column, rng))
  const fault = rng.below(400)
  if (fault === 0) cells.pop()
  else if (fault === 1) cells.push('x')
  else if (fault === 2) cells[Column.name] = '"Old" Town Hall'
  return cells.join(',') + (rng.below(3) === 0 ? '\n' : '\r\n')
}

type Feed = {
  text: string
  /** Where each frame's first row starts. */
  starts: number[]
}

function makeFeed(): Feed {
  const rng = new Rng(77)
  const pool = makePool(20_000, 2)
  const parts: string[] = []
  const starts: number[] = []
  let length = 0
  const write = (part: string) => {
    parts.push(part)
    length += part.length
  }
  for (const [i, screen] of pool.entries()) {
    starts.push(length)
    write(writeRow(screen, rng))
    if (rng.below(25) === 0) write(writeRow(pool[rng.below(i + 1)]!, rng))
    if (rng.below(50) === 0) write(rng.below(2) === 0 ? '\n' : '  \r\n')
  }
  write('SCR-999999,"Harbour Street 1')
  return { text: parts.join(''), starts }
}

// --- Hashing

function hashError(hash: Hash, error: RowError): void {
  switch (error.kind) {
    case 'columns':
      hash.add(0)
      hash.add(error.line)
      hash.add(error.found)
      break
    case 'malformed':
      hash.add(1)
      hash.add(error.line)
      break
    case 'missing':
      hash.add(2)
      hash.add(error.line)
      hash.add(error.column)
      break
    case 'invalid':
      hash.add(3)
      hash.add(error.line)
      hash.add(error.column)
      hash.addString(error.text)
      break
    case 'duplicate':
      hash.add(4)
      hash.add(error.line)
      hash.addString(error.code)
      hash.add(error.firstLine)
      break
  }
}

function hashFrame(hash: Hash, f: Frame, withText: boolean): void {
  hash.addFloat(f.lat)
  hash.addFloat(f.lon)
  for (const n of [f.width, f.height, f.floorCents, f.weeklyImpressions, f.openHour, f.closeHour, f.tags.length]) hash.add(n)
  if (withText) for (const text of [f.code, f.name, f.country, f.city, f.venue, ...f.tags]) hash.addString(text)
}

const feed = makeFeed()

run((i) => {
  const skipped = new Rng(i).below(5000)
  const { frames, errors } = ingest(feed.text.slice(feed.starts[skipped]))
  const hash = new Hash()
  hash.add(frames.length)
  for (const [n, frame] of frames.entries()) hashFrame(hash, frame, n % 8 === 0)
  hash.add(errors.length)
  for (const error of errors) hashError(hash, error)
  return hash.value
})
