import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, makePool } from '../../lib/ts/pool.ts'

const ROWS = 500_000
const SCREENS = 20_000
const CAMPAIGNS = 1500
const DAYS = 90
const QUERIES = 10
const TOP = 10
const MIN_GROUP_ROWS = 5
const SEASONS = ['spring', 'summer', 'autumn', 'winter']
const PRODUCTS = ['coffee', 'shoes', 'phone', 'car', 'bank', 'travel', 'juice', 'games', 'books', 'music', 'pizza', 'garden']
const WORDS = [...SEASONS, ...PRODUCTS]
const SECONDS = [5, 10, 15, 20, 30]
const RANKINGS = ['total', 'average', 'rows'] as const

class TextColumn {
  /** The distinct values; a code is a place in this list. */
  readonly values: string[] = []
  readonly codes = new Uint16Array(ROWS)
  private readonly codeOf = new Map<string, number>()

  set(row: number, value: string): void {
    let code = this.codeOf.get(value)
    if (code === undefined) {
      code = this.values.length
      this.values.push(value)
      this.codeOf.set(value, code)
    }
    this.codes[row] = code
  }
}

class Plays {
  readonly day = new Int32Array(ROWS)
  readonly hour = new Int32Array(ROWS)
  readonly seconds = new Int32Array(ROWS)
  readonly impressions = new Int32Array(ROWS)
  readonly cents = new Int32Array(ROWS)
  readonly country = new TextColumn()
  readonly city = new TextColumn()
  readonly venue = new TextColumn()
  readonly format = new TextColumn()
  readonly campaign = new TextColumn()
  readonly advertiser = new TextColumn()
}

type Filter =
  | { kind: 'range'; column: Int32Array; min: number; max: number }
  | { kind: 'oneOf'; column: TextColumn; values: string[] }
  | { kind: 'contains'; column: TextColumn; text: string }

type Query = {
  filters: Filter[]
  groupBy: [TextColumn, TextColumn]
  measure: Int32Array
  ranking: (typeof RANKINGS)[number]
}

type Group = {
  labels: [string, string]
  rows: number
  total: number
  average: number
}

type Report = { selected: number; groups: number; top: Group[] }

function makePlays(): Plays {
  const campaignRng = new Rng(6)
  const campaigns = Array.from({ length: CAMPAIGNS }, (_, c) => ({
    name: `${SEASONS[campaignRng.below(4)]!} ${PRODUCTS[campaignRng.below(12)]!} ${c}`,
    advertiser: `advertiser ${campaignRng.below(200)}`,
  }))
  const pool = makePool(SCREENS, 5)
  const rng = new Rng(7)
  const plays = new Plays()
  for (let row = 0; row < ROWS; row++) {
    const u = rng.float()
    const screen = pool[Math.floor(u * u * SCREENS)]!
    const v = rng.float()
    const campaign = campaigns[Math.floor(v * v * CAMPAIGNS)]!
    plays.day[row] = Math.floor((row * DAYS) / ROWS)
    plays.hour[row] = screen.openHour + rng.below(screen.closeHour - screen.openHour)
    plays.seconds[row] = SECONDS[rng.below(5)]!
    plays.impressions[row] = 1 + Math.floor((screen.weeklyImpressions * (50 + rng.below(100))) / 10_000)
    plays.cents[row] = 1 + Math.floor((screen.floorCents * (100 + rng.below(200))) / 1000)
    plays.country.set(row, screen.country)
    plays.city.set(row, screen.city)
    plays.venue.set(row, screen.venue)
    plays.format.set(row, `${screen.width}x${screen.height}`)
    plays.campaign.set(row, campaign.name)
    plays.advertiser.set(row, campaign.advertiser)
  }
  return plays
}

function drawQuery(rng: Rng, plays: Plays): Query {
  const hour = rng.below(16)
  const hours: Filter = { kind: 'range', column: plays.hour, min: hour, max: hour + 4 + rng.below(8) }
  const day = rng.below(60)
  const days: Filter = { kind: 'range', column: plays.day, min: day, max: day + 14 + rng.below(28) }
  const filters = [hours, days, drawTextFilter(rng, plays)]
  const first = rng.below(3)
  const { country, city, venue, format, campaign, advertiser } = plays
  const textColumns = [country, city, venue, format, campaign, advertiser]
  const a = rng.below(6)
  const b = (a + 1 + rng.below(5)) % 6
  return {
    filters: [...filters.slice(first), ...filters.slice(0, first)],
    groupBy: [textColumns[a]!, textColumns[b]!],
    measure: [plays.cents, plays.impressions, plays.seconds][rng.below(3)]!,
    ranking: RANKINGS[rng.below(3)]!,
  }
}

function drawTextFilter(rng: Rng, plays: Plays): Filter {
  if (rng.below(2) === 0) {
    const values = Array.from({ length: 3 + rng.below(4) }, () => COUNTRIES[rng.below(12)]!)
    return { kind: 'oneOf', column: plays.country, values }
  }
  return { kind: 'contains', column: plays.campaign, text: WORDS[rng.below(16)]! }
}

/** Keeps the rows that match, in place, and returns the part of `rows` that has them. */
function narrow(rows: Uint32Array, filter: Filter): Uint32Array {
  switch (filter.kind) {
    case 'range':
      return narrowByRange(rows, filter.column, filter.min, filter.max)
    case 'oneOf':
      return narrowByText(rows, filter.column, (value) => filter.values.includes(value))
    case 'contains':
      return narrowByText(rows, filter.column, (value) => value.includes(filter.text))
  }
}

function narrowByRange(rows: Uint32Array, column: Int32Array, min: number, max: number): Uint32Array {
  let kept = 0
  for (const row of rows) {
    const value = column[row]!
    if (value >= min && value <= max) rows[kept++] = row
  }
  return rows.subarray(0, kept)
}

function narrowByText(rows: Uint32Array, column: TextColumn, isMatch: (value: string) => boolean): Uint32Array {
  const { codes } = column
  const matches = column.values.map(isMatch)
  let kept = 0
  for (const row of rows) {
    if (matches[codes[row]!]!) rows[kept++] = row
  }
  return rows.subarray(0, kept)
}

function runQuery({ filters, groupBy, measure, ranking }: Query): Report {
  let selected: Uint32Array = Uint32Array.from({ length: ROWS }, (_, row) => row)
  for (const filter of filters) selected = narrow(selected, filter)

  const [a, b] = groupBy
  const rows = new Int32Array(a.values.length * b.values.length)
  const totals = new Float64Array(rows.length)
  for (const row of selected) {
    const group = a.codes[row]! * b.values.length + b.codes[row]!
    rows[group]!++
    totals[group]! += measure[row]!
  }

  let groups = 0
  const top: Group[] = []
  for (let g = 0; g < rows.length; g++) {
    if (rows[g] === 0) continue
    groups++
    if (rows[g]! < MIN_GROUP_ROWS) continue
    const values = { rows: rows[g]!, total: totals[g]!, average: totals[g]! / rows[g]! }
    let at = top.length
    while (at > 0 && top[at - 1]![ranking] < values[ranking]) at--
    if (at === TOP) continue
    const labels: [string, string] = [a.values[Math.floor(g / b.values.length)]!, b.values[g % b.values.length]!]
    top.splice(at, 0, { labels, ...values })
    if (top.length > TOP) top.pop()
  }
  return { selected: selected.length, groups, top }
}

const plays = makePlays()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < QUERIES; n++) {
    const { selected, groups, top } = runQuery(drawQuery(rng, plays))
    hash.add(selected)
    hash.add(groups)
    for (const { labels, rows, total, average } of top) {
      for (const label of labels) hash.addString(label)
      hash.add(rows)
      hash.add(total)
      hash.addFloat(average)
    }
  }
  return hash.value
})
