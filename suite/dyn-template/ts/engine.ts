export type Value = string | number | boolean | Value[] | { [name: string]: Value }

type DateFormat = 'day' | 'time' | 'iso'

type Filter =
  | { kind: 'upper' }
  | { kind: 'money'; currency: string }
  | { kind: 'pad'; width: number }
  | { kind: 'date'; format: DateFormat }

export type Node =
  | { kind: 'text'; text: string }
  | { kind: 'output'; path: string[]; filters: Filter[] }
  | { kind: 'each'; path: string[]; body: Node[] }
  | { kind: 'if'; path: string[]; yes: Node[]; no: Node[] }

export function parse(source: string): Node[] {
  return new Parser(source).template()
}

class Parser {
  private readonly source: string
  private pos = 0

  constructor(source: string) {
    this.source = source
  }

  template(): Node[] {
    const { nodes, end } = this.block()
    if (end !== '') throw new Error(`unexpected {{${end}}}`)
    return nodes
  }

  /** Reads up to an `else` or closing tag and returns that tag, or '' at the end of the source. */
  private block(): { nodes: Node[]; end: string } {
    const nodes: Node[] = []
    while (true) {
      const open = this.source.indexOf('{{', this.pos)
      const text = this.source.slice(this.pos, open === -1 ? undefined : open)
      if (text !== '') nodes.push({ kind: 'text', text })
      if (open === -1) return { nodes, end: '' }
      const close = this.source.indexOf('}}', open)
      if (close === -1) throw new Error(`unclosed tag at ${open}`)
      this.pos = close + 2

      const tag = this.source.slice(open + 2, close).trim()
      if (tag === 'else' || tag.startsWith('/')) return { nodes, end: tag }
      if (tag.startsWith('#each ')) {
        nodes.push({ kind: 'each', path: parsePath(tag.slice(6)), body: this.blockUntil('/each') })
      } else if (tag.startsWith('#if ')) {
        nodes.push(this.conditional(parsePath(tag.slice(4))))
      } else {
        nodes.push(parseOutput(tag))
      }
    }
  }

  private blockUntil(closing: string): Node[] {
    const { nodes, end } = this.block()
    if (end !== closing) throw new Error(`expected {{${closing}}}, found {{${end}}}`)
    return nodes
  }

  private conditional(path: string[]): Node {
    const { nodes: yes, end } = this.block()
    if (end === 'else') return { kind: 'if', path, yes, no: this.blockUntil('/if') }
    if (end !== '/if') throw new Error(`expected {{/if}}, found {{${end}}}`)
    return { kind: 'if', path, yes, no: [] }
  }
}

function parsePath(text: string): string[] {
  const path = text.trim().split('.')
  if (path.includes('') || path[0]!.startsWith('#')) throw new Error(`bad path: ${text}`)
  return path
}

function parseOutput(tag: string): Node {
  const [path, ...filters] = tag.split('|')
  return { kind: 'output', path: parsePath(path!), filters: filters.map(parseFilter) }
}

function parseFilter(text: string): Filter {
  const [name, arg = ''] = text.trim().split(':')
  switch (name) {
    case 'upper':
      return { kind: 'upper' }
    case 'money':
      return { kind: 'money', currency: arg }
    case 'pad':
      if (!/^[0-9]{1,4}$/.test(arg)) break
      return { kind: 'pad', width: Number(arg) }
    case 'date':
      if (arg !== 'day' && arg !== 'time' && arg !== 'iso') break
      return { kind: 'date', format: arg }
  }
  throw new Error(`bad filter: ${text}`)
}

/** Later scopes are inner ones: they hide the names of earlier ones. */
export function render(template: Node[], scopes: Value[]): string {
  const renderer = new Renderer(scopes)
  renderer.renderAll(template)
  return renderer.html
}

class Renderer {
  html = ''
  private readonly scopes: Value[]

  constructor(scopes: Value[]) {
    this.scopes = [...scopes]
  }

  renderAll(nodes: Node[]): void {
    for (const node of nodes) this.render(node)
  }

  private render(node: Node): void {
    switch (node.kind) {
      case 'text':
        this.html += node.text
        break
      case 'output': {
        let value = this.lookup(node.path)
        if (value === undefined) break
        for (const filter of node.filters) value = applyFilter(filter, value)
        this.html += escapeHtml(textOf(value))
        break
      }
      case 'each': {
        const items = this.lookup(node.path)
        if (!Array.isArray(items)) break
        for (const item of items) {
          this.scopes.push(item)
          this.renderAll(node.body)
          this.scopes.pop()
        }
        break
      }
      case 'if':
        this.renderAll(isTrue(this.lookup(node.path)) ? node.yes : node.no)
        break
    }
  }

  private lookup(path: string[]): Value | undefined {
    let value = this.resolve(path[0]!)
    for (let i = 1; i < path.length && value !== undefined; i++) value = member(value, path[i]!)
    return value
  }

  private resolve(name: string): Value | undefined {
    if (name === 'this') return this.scopes.at(-1)
    for (let i = this.scopes.length - 1; i >= 0; i--) {
      const value = member(this.scopes[i]!, name)
      if (value !== undefined) return value
    }
    return undefined
  }
}

export function member(value: Value, name: string): Value | undefined {
  return typeof value === 'object' && !Array.isArray(value) ? value[name] : undefined
}

export function isTrue(value: Value | undefined): boolean {
  if (Array.isArray(value)) return value.length > 0
  return value !== undefined && value !== false && value !== 0 && value !== ''
}

export function textOf(value: Value): string {
  return typeof value === 'object' ? '' : String(value)
}

export function applyFilter(filter: Filter, value: Value): Value {
  switch (filter.kind) {
    case 'upper':
      return textOf(value).toUpperCase()
    case 'money':
      return typeof value === 'number' ? formatMoney(value, filter.currency) : ''
    case 'pad':
      return textOf(value).padStart(filter.width, '0')
    case 'date':
      return typeof value === 'number' ? formatDate(value, filter.format) : ''
  }
}

function formatMoney(cents: number, currency: string): string {
  let out = cents < 0 ? '-' : ''
  if (currency === 'EUR') out += '€'
  else if (currency === 'GBP') out += '£'
  else out += `${currency} `
  const amount = Math.abs(cents)
  const digits = String(Math.floor(amount / 100))
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) out += ','
    out += digits[i]!
  }
  return `${out}.${pad2(amount % 100)}`
}

const WEEKDAYS = ['Thu', 'Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed']
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

function formatDate(epochSeconds: number, format: DateFormat): string {
  const minutes = Math.floor(epochSeconds / 60)
  if (format === 'time') return `${pad2(Math.floor(minutes / 60) % 24)}:${pad2(minutes % 60)}`
  const days = Math.floor(minutes / 1440)
  const { year, month, day } = civilDate(days)
  if (format === 'iso') return `${year}-${pad2(month)}-${pad2(day)}`
  return `${WEEKDAYS[days % 7]!} ${day} ${MONTHS[month - 1]!}`
}

/** Days since 1970 to a Gregorian date, counting years from 1 March so that the leap day comes last. */
function civilDate(days: number): { year: number; month: number; day: number } {
  const z = days + 719_468
  const era = Math.floor(z / 146_097)
  const dayOfEra = z % 146_097
  const leapDays = Math.floor(dayOfEra / 1460) - Math.floor(dayOfEra / 36_524) + Math.floor(dayOfEra / 146_096)
  const yearOfEra = Math.floor((dayOfEra - leapDays) / 365)
  const dayOfYear = dayOfEra - (365 * yearOfEra + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100))
  const m = Math.floor((5 * dayOfYear + 2) / 153)
  const month = m < 10 ? m + 3 : m - 9
  return {
    year: era * 400 + yearOfEra + (month <= 2 ? 1 : 0),
    month,
    day: dayOfYear - Math.floor((153 * m + 2) / 5) + 1,
  }
}

function pad2(n: number): string {
  return String(n).padStart(2, '0')
}

function escapeHtml(text: string): string {
  let escaped = ''
  let copied = 0
  for (let i = 0; i < text.length; i++) {
    const entity = entityOf(text.charCodeAt(i))
    if (entity === '') continue
    escaped += text.slice(copied, i) + entity
    copied = i + 1
  }
  return escaped + text.slice(copied)
}

function entityOf(char: number): string {
  switch (char) {
    case 0x26:
      return '&amp;'
    case 0x3c:
      return '&lt;'
    case 0x3e:
      return '&gt;'
    case 0x22:
      return '&quot;'
    case 0x27:
      return '&#39;'
    default:
      return ''
  }
}
