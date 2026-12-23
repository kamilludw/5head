import { readFileSync } from 'node:fs'

const CURRENCIES = ['DKK', 'EUR', 'GBP', 'NOK', 'PLN', 'SEK']
const COUNTRIES = ['BE', 'DK', 'ES', 'FI', 'GB', 'IE', 'NL', 'NO', 'PL', 'SE']
const DAYS_BEFORE_1970 = 719_162
const VENUES = ['airport', 'bus_shelter', 'cinema', 'gym', 'mall', 'metro', 'office', 'pub', 'rail', 'retail', 'street', 'supermarket']

type JsonObject = Record<string, unknown>
type Finding = { path: string; message: string }
type Creative = { id: string | undefined }
type Campaign = {
  id: string | undefined
  days: number | undefined
  budgetCents: number | undefined
  countries: string[]
  creatives: string[]
  isValid: boolean
}

function isObject(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** Reads values out of generic JSON. A value that is missing or wrong is reported and comes back undefined. */
class Reader {
  readonly errors: Finding[] = []
  readonly warnings: Finding[] = []

  error(path: string, message: string): undefined {
    this.errors.push({ path, message })
  }

  object(value: unknown, path: string, properties: string[]): JsonObject | undefined {
    if (!isObject(value)) return this.error(path, 'must be an object')
    for (const key of Object.keys(value)) {
      if (!properties.includes(key)) this.warnings.push({ path: `${path}.${key}`, message: 'is not a known property' })
    }
    return value
  }

  integer(parent: JsonObject, key: string, path: string, min: number, max: number): number | undefined {
    const value = parent[key]
    if (value === undefined) return this.error(`${path}.${key}`, 'is missing')
    if (typeof value !== 'number' || !Number.isInteger(value)) return this.error(`${path}.${key}`, 'must be a whole number')
    if (value < min || value > max) return this.error(`${path}.${key}`, `must be from ${min} to ${max}, not ${value}`)
    return value
  }

  text(parent: JsonObject, key: string, path: string): string | undefined {
    const value = parent[key]
    if (value === undefined) return this.error(`${path}.${key}`, 'is missing')
    if (typeof value !== 'string' || value === '') return this.error(`${path}.${key}`, 'must be a text that is not empty')
    return value
  }

  /** An id that is not in `taken` yet; it is added. */
  id(parent: JsonObject, path: string, taken: Set<string>): string | undefined {
    const id = this.text(parent, 'id', path)
    if (id === undefined) return undefined
    if (![...id].every(isIdChar)) return this.error(`${path}.id`, 'may only have a-z, 0-9 and hyphens')
    if (taken.has(id)) this.error(`${path}.id`, `"${id}" is taken`)
    taken.add(id)
    return id
  }

  /** Days since 1970-01-01. */
  date(parent: JsonObject, key: string, path: string): number | undefined {
    const text = this.text(parent, key, path)
    if (text === undefined) return undefined
    return parseDate(text) ?? this.error(`${path}.${key}`, `"${text}" is not a date`)
  }

  list(parent: JsonObject, key: string, path: string): unknown[] {
    const value = parent[key]
    if (Array.isArray(value) && value.length > 0) return value as unknown[]
    this.error(`${path}.${key}`, value === undefined ? 'is missing' : 'must be a list that is not empty')
    return []
  }

  /** The entries of a list that `isKnown` accepts, without repeats. */
  names(parent: JsonObject, key: string, path: string, isKnown: (name: string) => boolean): string[] {
    const names: string[] = []
    for (const [i, value] of this.list(parent, key, path).entries()) {
      const at = `${path}.${key}[${i}]`
      if (typeof value !== 'string') this.error(at, 'must be a text')
      else if (!isKnown(value)) this.error(at, `"${value}" is unknown`)
      else if (names.includes(value)) this.error(at, `"${value}" is there twice`)
      else names.push(value)
    }
    return names
  }
}

function isIdChar(char: string): boolean {
  return (char >= 'a' && char <= 'z') || (char >= '0' && char <= '9') || char === '-'
}

/** Days since 1970-01-01, if `text` is a real date written as YYYY-MM-DD. */
function parseDate(text: string): number | undefined {
  if (text.length !== 10 || text[4] !== '-' || text[7] !== '-') return undefined
  const digits = text.slice(0, 4) + text.slice(5, 7) + text.slice(8)
  if (![...digits].every((char) => char >= '0' && char <= '9')) return undefined
  const year = Number(digits.slice(0, 4))
  const month = Number(digits.slice(4, 6))
  const day = Number(digits.slice(6))
  if (month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month)) return undefined
  let days = day - 1
  for (let m = 1; m < month; m++) days += daysInMonth(year, m)
  const past = year - 1
  return days + past * 365 + Math.floor(past / 4) - Math.floor(past / 100) + Math.floor(past / 400) - DAYS_BEFORE_1970
}

function daysInMonth(year: number, month: number): number {
  if (month === 2) return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0 ? 29 : 28
  return month === 4 || month === 6 || month === 9 || month === 11 ? 30 : 31
}

function readCreative(reader: Reader, value: unknown, path: string, taken: Set<string>): Creative {
  const creative = reader.object(value, path, ['id', 'width', 'height', 'seconds'])
  if (creative === undefined) return { id: undefined }
  const id = reader.id(creative, path, taken)
  reader.integer(creative, 'width', path, 1, 7680)
  reader.integer(creative, 'height', path, 1, 7680)
  reader.integer(creative, 'seconds', path, 5, 60)
  return { id }
}

const CAMPAIGN_PROPERTIES = ['id', 'advertiser', 'start', 'end', 'budgetCents', 'dailyCapCents', 'maxCpmCents', 'countries', 'venues', 'hours', 'creatives']

function readCampaign(reader: Reader, value: unknown, path: string, taken: Set<string>, creativeIds: Set<string>): Campaign {
  const errorsBefore = reader.errors.length
  const campaign = reader.object(value, path, CAMPAIGN_PROPERTIES)
  if (campaign === undefined) {
    return { id: undefined, days: undefined, budgetCents: undefined, countries: [], creatives: [], isValid: false }
  }
  const id = reader.id(campaign, path, taken)
  reader.text(campaign, 'advertiser', path)

  const start = reader.date(campaign, 'start', path)
  const end = reader.date(campaign, 'end', path)
  let days: number | undefined
  if (start !== undefined && end !== undefined) {
    if (end < start) reader.error(`${path}.end`, 'is before the start')
    else days = end - start + 1
  }

  const budgetCents = reader.integer(campaign, 'budgetCents', path, 1, 1_000_000_000)
  const dailyCapCents = reader.integer(campaign, 'dailyCapCents', path, 1, budgetCents ?? 1_000_000_000)
  if (budgetCents !== undefined && dailyCapCents !== undefined && days !== undefined && dailyCapCents * days < budgetCents) {
    const message = `allows only ${formatCents(dailyCapCents * days)} of ${formatCents(budgetCents)} to be spent`
    reader.warnings.push({ path: `${path}.dailyCapCents`, message })
  }
  reader.integer(campaign, 'maxCpmCents', path, 50, 10_000)

  const countries = reader.names(campaign, 'countries', path, (name) => COUNTRIES.includes(name))
  reader.names(campaign, 'venues', path, (name) => VENUES.includes(name))
  const hours = reader.object(campaign['hours'], `${path}.hours`, ['from', 'to'])
  if (hours !== undefined) {
    const from = reader.integer(hours, 'from', `${path}.hours`, 0, 23)
    reader.integer(hours, 'to', `${path}.hours`, (from ?? 0) + 1, 24)
  }
  const creatives = reader.names(campaign, 'creatives', path, (name) => creativeIds.has(name))
  return { id, days, budgetCents, countries, creatives, isValid: reader.errors.length === errorsBefore }
}

function formatCents(cents: number): string {
  let whole = String(Math.floor(cents / 100))
  let groups = ''
  while (whole.length > 3) {
    groups = `,${whole.slice(-3)}${groups}`
    whole = whole.slice(0, -3)
  }
  return `${whole}${groups}.${String(cents % 100).padStart(2, '0')}`
}

function formatFindings(title: string, findings: Finding[]): string[] {
  const sorted = findings.map(({ path, message }) => `  ${path.padEnd(32)} ${message}`).sort()
  return [`${title} (${findings.length})`, ...sorted, '']
}

function formatCampaign({ id, days, budgetCents, countries, isValid }: Campaign): string {
  const budget = budgetCents === undefined ? '-' : formatCents(budgetCents)
  const status = isValid ? 'ok' : 'has errors'
  return `  ${(id ?? '-').padEnd(24)} ${String(days ?? '-').padStart(4)} ${budget.padStart(14)}  ${status.padEnd(10)}  ${countries.join(' ')}`
}

function validate(config: unknown): string[] {
  const reader = new Reader()
  const root = reader.object(config, 'config', ['version', 'currency', 'creatives', 'campaigns']) ?? {}
  reader.integer(root, 'version', 'config', 1, 1)
  const currency = reader.text(root, 'currency', 'config')
  if (currency !== undefined && !CURRENCIES.includes(currency)) reader.error('config.currency', `"${currency}" is unknown`)

  const creativeIds = new Set<string>()
  const creatives = reader.list(root, 'creatives', 'config').map((value, i) => readCreative(reader, value, `creatives[${i}]`, creativeIds))
  const campaignIds = new Set<string>()
  const campaigns = reader
    .list(root, 'campaigns', 'config')
    .map((value, i) => readCampaign(reader, value, `campaigns[${i}]`, campaignIds, creativeIds))

  const used = new Set(campaigns.flatMap((campaign) => campaign.creatives))
  for (const [i, { id }] of creatives.entries()) {
    if (id !== undefined && !used.has(id)) reader.warnings.push({ path: `creatives[${i}]`, message: `"${id}" is not used` })
  }

  const valid = campaigns.filter((campaign) => campaign.isValid)
  const total = valid.reduce((sum, campaign) => sum + (campaign.budgetCents ?? 0), 0)
  return [
    `${creatives.length} creatives, ${campaigns.length} campaigns`,
    '',
    ...formatFindings('Errors', reader.errors),
    ...formatFindings('Warnings', reader.warnings),
    'Campaigns',
    `  ${'id'.padEnd(24)} days ${'budget'.padStart(14)}  ${'status'.padEnd(10)}  countries`,
    ...campaigns.map(formatCampaign),
    '',
    `${valid.length} of ${campaigns.length} campaigns are ok, with a budget of ${formatCents(total)} ${currency ?? ''}`,
  ]
}

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-validate <file>')
console.log(validate(JSON.parse(readFileSync(path, 'utf8'))).join('\n'))
