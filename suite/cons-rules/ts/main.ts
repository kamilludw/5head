import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CATEGORY_COUNT, COUNTRIES, type Screen, TAGS, VENUES, makePool } from '../../lib/ts/pool.ts'

const RULES = 120
const MAX_NUMBER = 1_000_000_000

const ERROR_KINDS = [
  'unexpectedCharacter',
  'unterminatedString',
  'numberTooLarge',
  'unexpectedToken',
  'unknownField',
  'unknownCategory',
  'typeMismatch',
] as const
type ErrorKind = (typeof ERROR_KINDS)[number]

class RuleError extends Error {
  readonly kind: ErrorKind
  readonly at: number

  constructor(kind: ErrorKind, at: number) {
    super(`${kind} at ${at}`)
    this.kind = kind
    this.at = at
  }
}

type Token = { at: number } & (
  | { kind: 'word' | 'symbol' | 'string'; text: string }
  | { kind: 'number'; value: number }
  | { kind: 'end' }
)

type TextField = 'country' | 'city' | 'venue'
type NumberField = 'floor' | 'impressions' | 'open' | 'close' | 'width' | 'height'
type Comparison = '<' | '<=' | '>' | '>=' | '==' | '!='

type Sum =
  | { kind: 'number'; value: number }
  | { kind: 'field'; field: NumberField }
  | { kind: 'arithmetic'; op: '+' | '-' | '*'; left: Sum; right: Sum }

type Rule =
  | { kind: 'constant'; value: boolean }
  | { kind: 'all'; parts: Rule[] }
  | { kind: 'any'; parts: Rule[] }
  | { kind: 'not'; part: Rule }
  | { kind: 'compare'; op: Comparison; left: Sum; right: Sum }
  | { kind: 'between'; value: Sum; low: number; high: number }
  | { kind: 'is'; field: TextField; value: string }
  | { kind: 'oneOf'; field: TextField; values: string[] }
  | { kind: 'hasTag'; tag: string }
  | { kind: 'blocks'; category: number }

const TEXT_FIELDS: readonly string[] = ['country', 'city', 'venue'] satisfies TextField[]
const NUMBER_FIELDS: readonly string[] = ['floor', 'impressions', 'open', 'close', 'width', 'height'] satisfies NumberField[]
const COMPARISONS: readonly string[] = ['<', '<=', '>', '>=', '==', '!='] satisfies Comparison[]

const isTextField = (word: string): word is TextField => TEXT_FIELDS.includes(word)
const isNumberField = (word: string): word is NumberField => NUMBER_FIELDS.includes(word)
const isComparison = (symbol: string): symbol is Comparison => COMPARISONS.includes(symbol)

const isLetter = (char: string): boolean => char >= 'a' && char <= 'z'
const isDigit = (char: string): boolean => char >= '0' && char <= '9'

function lex(text: string): Token[] {
  const tokens: Token[] = []
  let at = 0
  while (at < text.length) {
    const start = at
    const char = text[at]!
    at++
    if (char === ' ') continue
    if (isLetter(char)) {
      while (at < text.length && isLetter(text[at]!)) at++
      tokens.push({ kind: 'word', text: text.slice(start, at), at: start })
    } else if (isDigit(char)) {
      let value = Number(char)
      for (; at < text.length && isDigit(text[at]!); at++) {
        value = value * 10 + Number(text[at])
        if (value > MAX_NUMBER) throw new RuleError('numberTooLarge', start)
      }
      tokens.push({ kind: 'number', value, at: start })
    } else if (char === '"') {
      const end = text.indexOf('"', at)
      if (end === -1) throw new RuleError('unterminatedString', start)
      tokens.push({ kind: 'string', text: text.slice(at, end), at: start })
      at = end + 1
    } else if ('<>=!'.includes(char)) {
      if (text[at] === '=') at++
      const symbol = text.slice(start, at)
      if (!isComparison(symbol)) throw new RuleError('unexpectedCharacter', start)
      tokens.push({ kind: 'symbol', text: symbol, at: start })
    } else if ('(),+-*'.includes(char)) {
      tokens.push({ kind: 'symbol', text: char, at: start })
    } else {
      throw new RuleError('unexpectedCharacter', start)
    }
  }
  tokens.push({ kind: 'end', at })
  return tokens
}

class Parser {
  private readonly tokens: Token[]
  private position = 0

  constructor(tokens: Token[]) {
    this.tokens = tokens
  }

  parse(): Rule {
    const rule = this.any()
    if (this.peek().kind !== 'end') throw this.unexpected()
    return rule
  }

  private any(): Rule {
    const parts = [this.all()]
    while (this.accept('or')) parts.push(this.all())
    return parts.length === 1 ? parts[0]! : { kind: 'any', parts }
  }

  private all(): Rule {
    const parts = [this.unary()]
    while (this.accept('and')) parts.push(this.unary())
    return parts.length === 1 ? parts[0]! : { kind: 'all', parts }
  }

  private unary(): Rule {
    return this.accept('not') ? { kind: 'not', part: this.unary() } : this.test()
  }

  private test(): Rule {
    if (this.accept('(')) {
      const rule = this.any()
      this.expect(')')
      return rule
    }
    if (this.accept('true')) return { kind: 'constant', value: true }
    if (this.accept('false')) return { kind: 'constant', value: false }
    if (this.accept('between')) {
      this.expect('(')
      const value = this.sum()
      this.expect(',')
      const low = this.number()
      this.expect(',')
      const high = this.number()
      this.expect(')')
      return { kind: 'between', value, low, high }
    }
    if (this.accept('blocks')) {
      this.expect('(')
      const { at } = this.peek()
      const category = this.number()
      if (category < 0 || category >= CATEGORY_COUNT) throw new RuleError('unknownCategory', at)
      this.expect(')')
      return { kind: 'blocks', category }
    }
    if (this.accept('tag')) {
      this.expect('has')
      return { kind: 'hasTag', tag: this.string() }
    }
    const token = this.peek()
    if (token.kind === 'word' && isTextField(token.text)) {
      this.position++
      return this.textTest(token.text)
    }
    const left = this.sum()
    const op = this.comparison()
    return { kind: 'compare', op, left, right: this.sum() }
  }

  private textTest(field: TextField): Rule {
    if (this.accept('==')) return { kind: 'is', field, value: this.string() }
    if (this.accept('!=')) return { kind: 'not', part: { kind: 'is', field, value: this.string() } }
    const token = this.peek()
    if (token.kind === 'symbol' && isComparison(token.text)) throw new RuleError('typeMismatch', token.at)
    const negated = this.accept('not')
    this.expect('in')
    this.expect('(')
    const values = [this.string()]
    while (this.accept(',')) values.push(this.string())
    this.expect(')')
    const rule: Rule = { kind: 'oneOf', field, values }
    return negated ? { kind: 'not', part: rule } : rule
  }

  private sum(): Sum {
    let left = this.product()
    for (;;) {
      if (this.accept('+')) left = { kind: 'arithmetic', op: '+', left, right: this.product() }
      else if (this.accept('-')) left = { kind: 'arithmetic', op: '-', left, right: this.product() }
      else return left
    }
  }

  private product(): Sum {
    let left = this.factor()
    while (this.accept('*')) left = { kind: 'arithmetic', op: '*', left, right: this.factor() }
    return left
  }

  private factor(): Sum {
    const token = this.peek()
    if (token.kind !== 'word') return { kind: 'number', value: this.number() }
    if (isTextField(token.text)) throw new RuleError('typeMismatch', token.at)
    if (!isNumberField(token.text)) throw new RuleError('unknownField', token.at)
    this.position++
    return { kind: 'field', field: token.text }
  }

  private comparison(): Comparison {
    const token = this.peek()
    if (token.kind !== 'symbol' || !isComparison(token.text)) throw this.unexpected()
    this.position++
    return token.text
  }

  private number(): number {
    const sign = this.accept('-') ? -1 : 1
    const token = this.peek()
    if (token.kind === 'string') throw new RuleError('typeMismatch', token.at)
    if (token.kind !== 'number') throw this.unexpected()
    this.position++
    return sign * token.value
  }

  private string(): string {
    const token = this.peek()
    if (token.kind === 'number') throw new RuleError('typeMismatch', token.at)
    if (token.kind !== 'string') throw this.unexpected()
    this.position++
    return token.text
  }

  private peek(): Token {
    return this.tokens[this.position]!
  }

  /** Moves past the word or symbol if it is next. */
  private accept(text: string): boolean {
    const token = this.peek()
    const isNext = (token.kind === 'word' || token.kind === 'symbol') && token.text === text
    if (isNext) this.position++
    return isNext
  }

  private expect(text: string): void {
    if (!this.accept(text)) throw this.unexpected()
  }

  private unexpected(): RuleError {
    return new RuleError('unexpectedToken', this.peek().at)
  }
}

const NEGATED: Record<Comparison, Comparison> = { '<': '>=', '<=': '>', '>': '<=', '>=': '<', '==': '!=', '!=': '==' }
const MIRRORED: Record<Comparison, Comparison> = { '<': '>', '<=': '>=', '>': '<', '>=': '<=', '==': '==', '!=': '!=' }

function calculate(op: '+' | '-' | '*', a: number, b: number): number {
  switch (op) {
    case '+':
      return a + b
    case '-':
      return a - b
    case '*':
      return a * b
  }
}

function compare(op: Comparison, a: number, b: number): boolean {
  switch (op) {
    case '<':
      return a < b
    case '<=':
      return a <= b
    case '>':
      return a > b
    case '>=':
      return a >= b
    case '==':
      return a === b
    case '!=':
      return a !== b
  }
}

function simplifySum(sum: Sum): Sum {
  if (sum.kind !== 'arithmetic') return sum
  const left = simplifySum(sum.left)
  const right = simplifySum(sum.right)
  if (left.kind === 'number' && right.kind === 'number') {
    return { kind: 'number', value: calculate(sum.op, left.value, right.value) }
  }
  return { kind: 'arithmetic', op: sum.op, left, right }
}

function simplify(rule: Rule): Rule {
  switch (rule.kind) {
    case 'all':
    case 'any':
      return simplifyParts(rule.kind, rule.parts)
    case 'not':
      return negate(simplify(rule.part))
    case 'compare': {
      const left = simplifySum(rule.left)
      const right = simplifySum(rule.right)
      if (left.kind !== 'number') return { kind: 'compare', op: rule.op, left, right }
      if (right.kind !== 'number') return { kind: 'compare', op: MIRRORED[rule.op], left: right, right: left }
      return { kind: 'constant', value: compare(rule.op, left.value, right.value) }
    }
    case 'between': {
      const value = simplifySum(rule.value)
      if (rule.low > rule.high) return { kind: 'constant', value: false }
      if (value.kind !== 'number') return { ...rule, value }
      return { kind: 'constant', value: rule.low <= value.value && value.value <= rule.high }
    }
    case 'oneOf': {
      const values = [...new Set(rule.values)].sort()
      if (values.length === 1) return { kind: 'is', field: rule.field, value: values[0]! }
      return { kind: 'oneOf', field: rule.field, values }
    }
    case 'constant':
    case 'is':
    case 'hasTag':
    case 'blocks':
      return rule
  }
}

function negate(rule: Rule): Rule {
  if (rule.kind === 'constant') return { kind: 'constant', value: !rule.value }
  if (rule.kind === 'not') return rule.part
  if (rule.kind === 'compare') return { ...rule, op: NEGATED[rule.op] }
  return { kind: 'not', part: rule }
}

function simplifyParts(kind: 'all' | 'any', parts: Rule[]): Rule {
  const neutral = kind === 'all'
  const kept: Rule[] = []
  for (const part of parts) {
    const simple = simplify(part)
    if (simple.kind === kind) {
      kept.push(...simple.parts)
    } else if (simple.kind !== 'constant') {
      kept.push(simple)
    } else if (simple.value !== neutral) {
      return simple
    }
  }
  if (kept.length === 0) return { kind: 'constant', value: neutral }
  return kept.length === 1 ? kept[0]! : { kind, parts: kept }
}

function readNumber(field: NumberField, screen: Screen): number {
  switch (field) {
    case 'floor':
      return screen.floorCents
    case 'impressions':
      return screen.weeklyImpressions
    case 'open':
      return screen.openHour
    case 'close':
      return screen.closeHour
    case 'width':
      return screen.width
    case 'height':
      return screen.height
  }
}

function evaluate(sum: Sum, screen: Screen): number {
  switch (sum.kind) {
    case 'number':
      return sum.value
    case 'field':
      return readNumber(sum.field, screen)
    case 'arithmetic':
      return calculate(sum.op, evaluate(sum.left, screen), evaluate(sum.right, screen))
  }
}

function matches(rule: Rule, screen: Screen): boolean {
  switch (rule.kind) {
    case 'constant':
      return rule.value
    case 'all':
      return rule.parts.every((part) => matches(part, screen))
    case 'any':
      return rule.parts.some((part) => matches(part, screen))
    case 'not':
      return !matches(rule.part, screen)
    case 'compare':
      return compare(rule.op, evaluate(rule.left, screen), evaluate(rule.right, screen))
    case 'between': {
      const value = evaluate(rule.value, screen)
      return rule.low <= value && value <= rule.high
    }
    case 'is':
      return screen[rule.field] === rule.value
    case 'oneOf':
      return rule.values.includes(screen[rule.field])
    case 'hasTag':
      return screen.tags.includes(rule.tag)
    case 'blocks':
      return ((screen.blockedCategories >>> rule.category) & 1) === 1
  }
}

function formatSum(sum: Sum): string {
  switch (sum.kind) {
    case 'number':
      return String(sum.value)
    case 'field':
      return sum.field
    case 'arithmetic':
      return `${formatSum(sum.left)} ${sum.op} ${formatSum(sum.right)}`
  }
}

function format(rule: Rule): string {
  switch (rule.kind) {
    case 'constant':
      return String(rule.value)
    case 'all':
      return rule.parts.map((part) => (part.kind === 'any' ? `(${format(part)})` : format(part))).join(' and ')
    case 'any':
      return rule.parts.map(format).join(' or ')
    case 'not':
      return rule.part.kind === 'all' || rule.part.kind === 'any' ? `not (${format(rule.part)})` : `not ${format(rule.part)}`
    case 'compare':
      return `${formatSum(rule.left)} ${rule.op} ${formatSum(rule.right)}`
    case 'between':
      return `between(${formatSum(rule.value)}, ${rule.low}, ${rule.high})`
    case 'is':
      return `${rule.field} == "${rule.value}"`
    case 'oneOf':
      return `${rule.field} in (${rule.values.map((value) => `"${value}"`).join(', ')})`
    case 'hasTag':
      return `tag has "${rule.tag}"`
    case 'blocks':
      return `blocks(${rule.category})`
  }
}

function drawList(rng: Rng, from: string[]): string {
  return Array.from({ length: 1 + rng.below(5) }, () => `"${from[rng.below(from.length)]!}"`).join(', ')
}

function drawTest(rng: Rng): string {
  const op = COMPARISONS[rng.below(6)]!
  switch (rng.below(12)) {
    case 0:
      return `country in (${drawList(rng, COUNTRIES)})`
    case 1:
      return `country not in (${drawList(rng, COUNTRIES)})`
    case 2:
      return `venue in (${drawList(rng, VENUES)})`
    case 3:
      return `venue ${rng.below(2) === 0 ? '==' : '!='} "${VENUES[rng.below(16)]!}"`
    case 4:
      return `tag has "${TAGS[rng.below(32)]!}"`
    case 5:
      return `floor ${op} ${50 + rng.below(1950)}`
    case 6:
      return `${rng.below(200_000)} ${op} impressions`
    case 7: {
      const low = rng.below(9)
      return `between(open, ${low}, ${low - 1 + rng.below(6)})`
    }
    case 8:
      return `blocks(${rng.below(24)})`
    case 9:
      return `width * height ${op} ${1 + rng.below(8)} * 1000000`
    case 10:
      return `close - open ${op} ${10 + rng.below(8)} + ${rng.below(5)}`
    default:
      return rng.below(2) === 0 ? 'true' : `${rng.below(9)} * 2 ${op} ${rng.below(9)} - ${rng.below(9)}`
  }
}

/** Parts go without brackets half of the time, which leaves their grouping to precedence. */
function drawRule(rng: Rng, depth: number): string {
  if (depth === 0 || rng.below(5) === 0) return drawTest(rng)
  const drawPart = (): string => {
    const part = drawRule(rng, depth - 1)
    return rng.below(2) === 0 ? `(${part})` : part
  }
  const kind = rng.below(5)
  if (kind === 0) return `not ${drawPart()}`
  return Array.from({ length: 2 + rng.below(3) }, drawPart).join(kind <= 2 ? ' and ' : ' or ')
}

const INVALID_TESTS = ['floor == "GB"', 'country < 5', 'venue == 5', 'country * 2 > 5', 'blocks(24)', 'floor < 1000000001']

function damage(rng: Rng, text: string): string {
  const kind = rng.below(3)
  const at = rng.below(text.length)
  if (kind === 0) return text.slice(0, at)
  if (kind === 1) return `${text.slice(0, at)}${'"(),<$&x9'[rng.below(9)]!}${text.slice(at)}`
  return `${text} and ${INVALID_TESTS[rng.below(INVALID_TESTS.length)]!}`
}

function parse(text: string): Rule | RuleError {
  try {
    return new Parser(lex(text)).parse()
  } catch (error) {
    if (error instanceof RuleError) return error
    throw error
  }
}

const pool = makePool(6_000, 6)

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < RULES; n++) {
    let text = drawRule(rng, 3)
    if (rng.below(8) === 0) text = damage(rng, text)
    const parsed = parse(text)
    if (parsed instanceof RuleError) {
      hash.add(ERROR_KINDS.indexOf(parsed.kind))
      hash.add(parsed.at)
      continue
    }
    const rule = simplify(parsed)
    let count = 0
    let idSum = 0
    for (const screen of pool) {
      if (!matches(rule, screen)) continue
      count++
      idSum += screen.id
    }
    hash.addString(format(rule))
    hash.add(count)
    hash.add(idSum)
  }
  return hash.value
})
