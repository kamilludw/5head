export const FAULTS = ['unterminated', 'mismatch', 'entity', 'syntax', 'value'] as const
export type Fault = (typeof FAULTS)[number]

export class XmlError extends Error {
  readonly fault: Fault

  constructor(fault: Fault, at: number) {
    super(`${fault} at ${at}`)
    this.fault = fault
  }
}

// --- Reading

export type Tag = { name: string; attributes: { name: string; value: string }[] }
type Token = { kind: 'start'; tag: Tag } | { kind: 'end' } | { kind: 'text'; text: string } | { kind: 'eof' }

const LESS_THAN = 60

function isNameChar(char: number): boolean {
  const isLetter = (char >= 97 && char <= 122) || (char >= 65 && char <= 90)
  return isLetter || (char >= 48 && char <= 57) || char === 45 || char === 46 || char === 58 || char === 95
}

function isSpace(char: number): boolean {
  return char === 32 || char === 10 || char === 9 || char === 13
}

/** What stands between `&` and `;`. */
function characterOf(entity: string): string | undefined {
  switch (entity) {
    case 'amp':
      return '&'
    case 'lt':
      return '<'
    case 'gt':
      return '>'
    case 'quot':
      return '"'
    case 'apos':
      return "'"
  }
  if (!entity.startsWith('#')) return undefined
  const code = entity.startsWith('#x') ? Number(`0x${entity.slice(2)}`) : Number(entity.slice(1))
  return Number.isInteger(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : undefined
}

/** A pull parser. */
export class XmlReader {
  private readonly text: string
  private pos = 0
  /** The names of the open elements. */
  private readonly open: string[] = []
  /** The last tag closed itself: its end is still to come. */
  private selfClosed = false

  constructor(text: string) {
    this.text = text
  }

  error(fault: Fault): XmlError {
    return new XmlError(fault, this.pos)
  }

  /** The next child of the open element, which the caller must read to its end; undefined at the end of the open one. */
  nextChild(): Tag | undefined {
    for (;;) {
      const token = this.next()
      if (token.kind === 'start') return token.tag
      if (token.kind !== 'text') return undefined
    }
  }

  /** The text of the open element, up to its end. */
  readText(): string {
    let text = ''
    for (;;) {
      const token = this.next()
      if (token.kind === 'text') text += token.text
      else if (token.kind === 'start') this.skip()
      else return text.trim()
    }
  }

  /** Passes over the rest of the open element. */
  skip(): void {
    while (this.nextChild() !== undefined) this.skip()
  }

  attribute({ attributes }: Tag, name: string): string {
    const attribute = attributes.find((a) => a.name === name)
    if (attribute === undefined) throw this.error('value')
    return attribute.value
  }

  private next(): Token {
    if (this.selfClosed) {
      this.selfClosed = false
      this.open.pop()
      return { kind: 'end' }
    }
    while (this.pos < this.text.length) {
      if (this.text.charCodeAt(this.pos) !== LESS_THAN) return { kind: 'text', text: this.readCharacters() }
      if (this.enclosed('<!--', '-->') !== undefined || this.enclosed('<?', '?>') !== undefined) continue
      const cdata = this.enclosed('<![CDATA[', ']]>')
      if (cdata !== undefined) return { kind: 'text', text: cdata }
      const closed = this.enclosed('</', '>')
      if (closed === undefined) return { kind: 'start', tag: this.readTag() }
      if (this.open.pop() !== closed.trimEnd()) throw this.error('mismatch')
      return { kind: 'end' }
    }
    if (this.open.length > 0) throw this.error('unterminated')
    return { kind: 'eof' }
  }

  private readCharacters(): string {
    const end = this.text.indexOf('<', this.pos)
    const raw = this.text.slice(this.pos, end < 0 ? this.text.length : end)
    this.pos += raw.length
    return this.unescape(raw)
  }

  private readTag(): Tag {
    this.pos++
    const tag: Tag = { name: this.readName(), attributes: [] }
    for (;;) {
      while (isSpace(this.text.charCodeAt(this.pos))) this.pos++
      if (this.accept('>')) break
      if (this.accept('/>')) {
        this.selfClosed = true
        break
      }
      const name = this.readName()
      if (!this.accept('=')) throw this.error('syntax')
      const value = this.enclosed('"', '"') ?? this.enclosed("'", "'")
      if (value === undefined) throw this.error('syntax')
      tag.attributes.push({ name, value: this.unescape(value) })
    }
    this.open.push(tag.name)
    return tag
  }

  private readName(): string {
    const from = this.pos
    while (isNameChar(this.text.charCodeAt(this.pos))) this.pos++
    if (this.pos === from) throw this.error('syntax')
    return this.text.slice(from, this.pos)
  }

  private accept(mark: string): boolean {
    if (!this.text.startsWith(mark, this.pos)) return false
    this.pos += mark.length
    return true
  }

  /** If `opening` is next, moves past the `closing` after it and returns what is between them. */
  private enclosed(opening: string, closing: string): string | undefined {
    if (!this.accept(opening)) return undefined
    const from = this.pos
    const to = this.text.indexOf(closing, from)
    if (to < 0) throw this.error('unterminated')
    this.pos = to + closing.length
    return this.text.slice(from, to)
  }

  private unescape(raw: string): string {
    let at = raw.indexOf('&')
    if (at < 0) return raw
    let text = ''
    let from = 0
    while (at >= 0) {
      const end = raw.indexOf(';', at)
      const char = end < 0 ? undefined : characterOf(raw.slice(at + 1, end))
      if (char === undefined) throw this.error('entity')
      text += raw.slice(from, at) + char
      from = end + 1
      at = raw.indexOf('&', from)
    }
    return text + raw.slice(from)
  }
}

// --- Writing

export type Style = {
  /** Write URLs as CDATA. */
  cdata: boolean
  /** Write characters beyond ASCII as references. */
  references: boolean
}

type Attributes = [name: string, value: string][]

function escapeOf(code: number, references: boolean): string | undefined {
  switch (code) {
    case 38:
      return '&amp;'
    case 60:
      return '&lt;'
    case 62:
      return '&gt;'
    case 34:
      return '&quot;'
    case 39:
      return '&apos;'
  }
  if (!references || code < 128) return undefined
  return code < 256 ? `&#${code};` : `&#x${code.toString(16).toUpperCase()};`
}

export class XmlWriter {
  text = '<?xml version="1.0" encoding="UTF-8"?>\n'
  private readonly style: Style
  private readonly open: string[] = []

  constructor(style: Style) {
    this.style = style
  }

  start(name: string, attributes: Attributes = []): void {
    this.writeTag(name, attributes)
    this.text += '\n'
    this.open.push(name)
  }

  end(): void {
    const name = this.open.pop()!
    this.indent()
    this.text += `</${name}>\n`
  }

  element(name: string, text: string, attributes: Attributes = []): void {
    this.writeTag(name, attributes)
    this.text += `${this.escape(text)}</${name}>\n`
  }

  url(name: string, url: string, attributes: Attributes = []): void {
    if (!this.style.cdata) {
      this.element(name, url, attributes)
      return
    }
    this.writeTag(name, attributes)
    this.text += `<![CDATA[${url}]]></${name}>\n`
  }

  /** A line of markup as it stands. */
  raw(markup: string): void {
    this.indent()
    this.text += `${markup}\n`
  }

  private indent(): void {
    for (let n = this.open.length; n > 0; n--) this.text += '  '
  }

  private writeTag(name: string, attributes: Attributes): void {
    this.indent()
    this.text += `<${name}`
    for (const [attribute, value] of attributes) this.text += ` ${attribute}="${this.escape(value)}"`
    this.text += '>'
  }

  /** Copies the runs between the characters it replaces. */
  private escape(text: string): string {
    let escaped = ''
    let from = 0
    for (let i = 0; i < text.length; i++) {
      const code = text.codePointAt(i)!
      const replacement = escapeOf(code, this.style.references)
      if (replacement === undefined) continue
      escaped += text.slice(from, i) + replacement
      if (code > 0xffff) i++
      from = i + 1
    }
    return escaped + text.slice(from)
  }
}
