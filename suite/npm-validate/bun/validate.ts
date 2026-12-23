import { type Booking, COUNTRIES, VENUES } from '../ts/bookings.ts'

/** Named as in JSON Schema. */
type Rule = 'type' | 'required' | 'additionalProperties' | 'propertyNames' | 'minProperties' | 'minItems' | 'enum' | 'pattern' | 'minLength' | 'maxLength' | 'minimum' | 'maximum'
/** `path` leads to the value, or to its object if a field is missing or unknown. */
export type Issue = { path: string; rule: Rule }
type Fields = Record<string, unknown>

const ID = /^BK-[0-9]{6}$/
const EMAIL = /^[a-z.]+@[a-z]+\.com$/

// These return the rule that a value breaks. An absent field breaks none: `hasFields` reports it if it is required.

function integer(value: unknown, minimum: number, maximum = Infinity): Rule | undefined {
  if (value === undefined) return undefined
  if (typeof value !== 'number' || !Number.isInteger(value)) return 'type'
  if (value < minimum) return 'minimum'
  return value > maximum ? 'maximum' : undefined
}

function text(value: unknown, minLength = 0, maxLength = Infinity): Rule | undefined {
  if (value === undefined) return undefined
  if (typeof value !== 'string') return 'type'
  if (value.length < minLength) return 'minLength'
  return value.length > maxLength ? 'maxLength' : undefined
}

function matching(value: unknown, pattern: RegExp): Rule | undefined {
  if (value === undefined) return undefined
  if (typeof value !== 'string') return 'type'
  return pattern.test(value) ? undefined : 'pattern'
}

function oneOf(value: unknown, options: readonly string[]): Rule | undefined {
  if (value === undefined) return undefined
  if (typeof value !== 'string') return 'type'
  return options.includes(value) ? undefined : 'enum'
}

/** Adds to a list what is wrong with the parts of one booking. */
class Checker {
  private readonly issues: Issue[]

  constructor(issues: Issue[]) {
    this.issues = issues
  }

  checkBooking(booking: unknown): void {
    if (!this.hasFields(booking, '', ['id', 'advertiser', 'startDay', 'endDay', 'budgetCents', 'prices', 'lines', 'settings'], ['notes'])) return
    this.add('', 'id', matching(booking.id, ID))
    if (booking.advertiser !== undefined) this.checkAdvertiser(booking.advertiser)
    this.add('', 'startDay', integer(booking.startDay, 0, 730))
    this.add('', 'endDay', integer(booking.endDay, 0, 730))
    this.add('', 'budgetCents', integer(booking.budgetCents, 1, 1_000_000_000))
    if (booking.prices !== undefined) this.checkPrices(booking.prices)
    for (const [n, line] of this.itemsOf(booking.lines, '/lines', 1).entries()) this.checkLine(line, `/lines/${n}`)
    if (booking.settings !== undefined) this.checkSettings(booking.settings)
    this.add('', 'notes', text(booking.notes, 0, 200))
  }

  private checkAdvertiser(advertiser: unknown): void {
    if (!this.hasFields(advertiser, '/advertiser', ['name', 'email'])) return
    this.add('/advertiser', 'name', text(advertiser.name, 1, 40))
    this.add('/advertiser', 'email', matching(advertiser.email, EMAIL))
  }

  private checkPrices(prices: unknown): void {
    if (!this.isObject(prices, '/prices')) return
    const countries = Object.keys(prices)
    if (countries.length === 0) this.issues.push({ path: '/prices', rule: 'minProperties' })
    for (const country of countries) {
      if (!COUNTRIES.includes(country)) this.issues.push({ path: '/prices', rule: 'propertyNames' })
      this.add('/prices', country, integer(prices[country], 1))
    }
  }

  private checkLine(line: unknown, path: string): void {
    if (!this.hasFields(line, path, ['venue', 'width', 'height', 'hours'])) return
    this.add(path, 'venue', oneOf(line.venue, VENUES))
    this.add(path, 'width', integer(line.width, 1, 7680))
    this.add(path, 'height', integer(line.height, 1, 7680))
    const hoursPath = `${path}/hours`
    for (const [n, hour] of this.itemsOf(line.hours, hoursPath, 1).entries()) this.add(hoursPath, n, integer(hour, 0, 23))
  }

  private checkSettings(settings: unknown): void {
    if (!this.hasFields(settings, '/settings', [], ['pacing', 'report'])) return
    const { pacing, report } = settings
    if (pacing !== undefined && this.hasFields(pacing, '/settings/pacing', [], ['mode', 'dailyCapCents'])) {
      this.add('/settings/pacing', 'mode', text(pacing.mode))
      this.add('/settings/pacing', 'dailyCapCents', integer(pacing.dailyCapCents, 0))
    }
    if (report !== undefined && this.hasFields(report, '/settings/report', [], ['weekly', 'recipients'])) {
      if (report.weekly !== undefined && typeof report.weekly !== 'boolean') this.add('/settings/report', 'weekly', 'type')
      const recipientsPath = '/settings/report/recipients'
      for (const [n, recipient] of this.itemsOf(report.recipients, recipientsPath).entries()) this.add(recipientsPath, n, text(recipient))
    }
  }

  private add(path: string, name: string | number, broken: Rule | undefined): void {
    if (broken !== undefined) this.issues.push({ path: `${path}/${name}`, rule: broken })
  }

  private isObject(value: unknown, path: string): value is Fields {
    const isObject = typeof value === 'object' && value !== null && !Array.isArray(value)
    if (!isObject) this.issues.push({ path, rule: 'type' })
    return isObject
  }

  /** Whether `value` is an object whose fields can be looked at. Those that are missing or in neither list are reported here. */
  private hasFields(value: unknown, path: string, required: readonly string[], optional: readonly string[] = []): value is Fields {
    if (!this.isObject(value, path)) return false
    for (const name of required) if (value[name] === undefined) this.issues.push({ path, rule: 'required' })
    for (const name of Object.keys(value)) {
      if (!required.includes(name) && !optional.includes(name)) this.issues.push({ path, rule: 'additionalProperties' })
    }
    return true
  }

  /** The items of a list; none if it is absent or something else. */
  private itemsOf(value: unknown, path: string, minItems = 0): unknown[] {
    if (value === undefined) return []
    if (!Array.isArray(value)) {
      this.issues.push({ path, rule: 'type' })
      return []
    }
    if (value.length < minItems) this.issues.push({ path, rule: 'minItems' })
    return value
  }
}

/** Whether `value` is a valid booking. If not, everything that is wrong with it is added to `issues`. */
export function isBooking(value: unknown, issues: Issue[]): value is Booking {
  const before = issues.length
  new Checker(issues).checkBooking(value)
  return issues.length === before
}
