/** Named as in Zod, for whoever reads them. */
type Code = 'invalid_type' | 'invalid_value' | 'invalid_format' | 'invalid_union' | 'unrecognized_keys' | 'too_small' | 'too_big' | 'custom'
export type Issue = { path: (string | number)[]; code: Code }

/**
 * A value somewhere in a document. Reading it always gives something of the right type. What is wrong goes to the list
 * of issues, and reading goes on, to find the next mistake; so the result only counts if that list stays empty.
 */
export class Part {
  readonly value: unknown
  private issues: Issue[]
  private readonly parent: Part | undefined
  private readonly key: string | number

  constructor(value: unknown, issues: Issue[], parent?: Part, key: string | number = '') {
    this.value = value
    this.issues = issues
    this.parent = parent
    this.key = key
  }

  private get path(): (string | number)[] {
    return this.parent === undefined ? [] : [...this.parent.path, this.key]
  }

  report(code: Code): void {
    this.issues.push({ path: this.path, code })
  }

  /** Reports a value of the wrong kind. Whatever else is wrong with it, or inside it, follows from that and is not reported. */
  private reject(code: Code): void {
    this.report(code)
    this.issues = []
  }

  /** Makes sure that this is an object with no other fields than these. */
  expectFields(names: readonly string[]): void {
    if (!isObject(this.value)) return this.reject('invalid_type')
    if (Object.keys(this.value).some((name) => !names.includes(name))) this.report('unrecognized_keys')
  }

  field(name: string): Part {
    return new Part(isObject(this.value) ? this.value[name] : undefined, this.issues, this, name)
  }

  /** Which kind of object this is, according to the field `name`. */
  variant<T extends string>(name: string, kinds: readonly T[]): T {
    const field = this.field(name)
    const kind = kinds.find((candidate) => candidate === field.value)
    if (kind !== undefined) return kind
    if (isObject(this.value)) field.report('invalid_union')
    else this.report('invalid_type')
    this.issues = []
    return kinds[0]!
  }

  /** What `read` makes of it, or `fallback` if there is nothing to read. */
  or<T>(fallback: T, read: (part: Part) => T): T {
    return this.value === undefined ? fallback : read(this)
  }

  /** What the first reader makes of it, or the second if the first finds a mistake. */
  either<T>(first: (part: Part) => T, second: (part: Part) => T): T {
    const issues: Issue[] = []
    const result = first(new Part(this.value, issues))
    if (issues.length === 0) return result
    const otherIssues: Issue[] = []
    const otherResult = second(new Part(this.value, otherIssues))
    if (otherIssues.length > 0) this.report('invalid_union')
    return otherResult
  }

  items(min = 0, max = Infinity): Part[] {
    if (!Array.isArray(this.value)) {
      this.reject('invalid_type')
      return []
    }
    this.expectBetween(this.value.length, min, max)
    return this.value.map((item: unknown, n) => new Part(item, this.issues, this, n))
  }

  text(maxLength = Infinity): string {
    if (typeof this.value !== 'string') {
      this.reject('invalid_type')
      return ''
    }
    this.expectBetween(this.value.length, 0, maxLength)
    return this.value
  }

  matching(pattern: RegExp): string {
    const text = this.text()
    if (!pattern.test(text)) this.report('invalid_format')
    return text
  }

  oneOf<T extends string>(options: readonly T[]): T {
    const option = options.find((candidate) => candidate === this.value)
    if (option === undefined) this.report('invalid_value')
    return option ?? options[0]!
  }

  number(min: number, max = Infinity): number {
    if (typeof this.value !== 'number' || !Number.isFinite(this.value)) {
      this.reject('invalid_type')
      return NaN
    }
    this.expectBetween(this.value, min, max)
    return this.value
  }

  integer(min: number, max = Infinity): number {
    if (Number.isSafeInteger(this.value)) return this.number(min, max)
    this.reject('invalid_type')
    return NaN
  }

  boolean(): boolean {
    if (typeof this.value !== 'boolean') this.reject('invalid_type')
    return this.value === true
  }

  /** Reports a value, or a length, outside of the limits. */
  expectBetween(size: number, min: number, max: number): void {
    if (size < min) this.report('too_small')
    if (size > max) this.report('too_big')
  }
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}
