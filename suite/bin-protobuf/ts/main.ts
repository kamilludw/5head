import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen as PoolScreen, makePool } from '../../lib/ts/pool.ts'

const REQUESTS = 2048
const PER_ITERATION = 16_000
const NOW_US = 1_798_000_000_000_000
const PLACES = ['', 'Main hall', 'Café am Bahnhof', 'Østre gate', '駅前 2番', 'Rooftop 🌇 west']

type Request = {
  id: string
  receivedUs: number
  test: boolean
  screen: Screen
  spots: Spot[]
  blockedCategories: number[]
  blockedDomains: string[]
}
type Screen = {
  code: string
  place: string
  latMicro: number
  lonMicro: number
  width: number
  height: number
  token: Uint8Array
}
type Spot = { id: number; floor: number; impressions: number; durationsMs: number[]; deals: Deal[] }
type Deal = { id: string; price: number; balanceMicros: number }
/** What the reader does not know yet. */
type Trace = { session: number; shard: number; origin: string }

const VARINT = 0
const FIXED64 = 1
const BYTES = 2
const FIXED32 = 5

const MAX_VARINT_SIZE = 8

/** Takes doubles apart. */
const scratch = new DataView(new ArrayBuffer(8))

// --- Writing

class Writer {
  private bytes = new Uint8Array(512)
  private pos = 0

  finish(): Uint8Array {
    return this.bytes.subarray(0, this.pos)
  }

  int(field: number, n: number): void {
    if (n === 0) return
    this.varint((field << 3) | VARINT)
    this.varint(n)
  }

  signed(field: number, n: number): void {
    this.int(field, n < 0 ? -2 * n - 1 : 2 * n)
  }

  bool(field: number, value: boolean): void {
    this.int(field, value ? 1 : 0)
  }

  double(field: number, x: number): void {
    if (x === 0) return
    this.varint((field << 3) | FIXED64)
    this.reserve(8)
    scratch.setFloat64(0, x, true)
    for (let n = 0; n < 8; n++) this.bytes[this.pos++] = scratch.getUint8(n)
  }

  fixed32(field: number, n: number): void {
    if (n === 0) return
    this.varint((field << 3) | FIXED32)
    this.reserve(4)
    for (let shift = 0; shift < 32; shift += 8) this.bytes[this.pos++] = n >>> shift
  }

  text(field: number, text: string): void {
    if (text !== '') this.textElement(field, text)
  }

  /** Written even if empty. */
  textElement(field: number, text: string): void {
    const start = this.open(field)
    this.utf8(text)
    this.close(start)
  }

  blob(field: number, bytes: Uint8Array): void {
    if (bytes.length === 0) return
    const start = this.open(field)
    this.reserve(bytes.length)
    this.bytes.set(bytes, this.pos)
    this.pos += bytes.length
    this.close(start)
  }

  packed(field: number, numbers: number[]): void {
    if (numbers.length === 0) return
    const start = this.open(field)
    for (const n of numbers) this.varint(n)
    this.close(start)
  }

  /** Starts something nested; returns where its content starts, for `close`. */
  open(field: number): number {
    this.varint((field << 3) | BYTES)
    this.reserve(1)
    this.pos++
    return this.pos
  }

  close(start: number): void {
    const length = this.pos - start
    let extra = 0
    for (let rest = length; rest > 127; rest >>= 7) extra++
    if (extra > 0) {
      this.reserve(extra)
      this.bytes.copyWithin(start + extra, start, this.pos)
    }
    this.pos = start - 1
    this.varint(length)
    this.pos += length
  }

  private varint(n: number): void {
    this.reserve(MAX_VARINT_SIZE)
    let rest = n
    for (; rest > 0x7fffffff; rest = Math.floor(rest / 128)) this.bytes[this.pos++] = (rest % 128) | 128
    for (; rest > 127; rest >>= 7) this.bytes[this.pos++] = (rest & 127) | 128
    this.bytes[this.pos++] = rest
  }

  private utf8(text: string): void {
    this.reserve(3 * text.length)
    const { bytes } = this
    for (let n = 0; n < text.length; n++) {
      const code = text.codePointAt(n)!
      if (code < 0x80) {
        bytes[this.pos++] = code
        continue
      }
      if (code < 0x800) {
        bytes[this.pos++] = 0xc0 | (code >> 6)
      } else {
        if (code < 0x10000) {
          bytes[this.pos++] = 0xe0 | (code >> 12)
        } else {
          bytes[this.pos++] = 0xf0 | (code >> 18)
          bytes[this.pos++] = 0x80 | ((code >> 12) & 63)
          n++ // It took two units.
        }
        bytes[this.pos++] = 0x80 | ((code >> 6) & 63)
      }
      bytes[this.pos++] = 0x80 | (code & 63)
    }
  }

  private reserve(size: number): void {
    if (this.pos + size <= this.bytes.length) return
    const bigger = new Uint8Array(Math.max(2 * this.bytes.length, this.pos + size))
    bigger.set(this.bytes)
    this.bytes = bigger
  }
}

function writeScreen(w: Writer, screen: Screen): void {
  w.text(1, screen.code)
  w.text(2, screen.place)
  w.signed(3, screen.latMicro)
  w.signed(4, screen.lonMicro)
  w.int(5, screen.width)
  w.int(6, screen.height)
  w.blob(7, screen.token)
}

function writeDeal(w: Writer, deal: Deal): void {
  w.text(1, deal.id)
  w.double(2, deal.price)
  w.signed(3, deal.balanceMicros)
}

function writeSpot(w: Writer, spot: Spot): void {
  w.int(1, spot.id)
  w.double(2, spot.floor)
  w.double(3, spot.impressions)
  w.packed(4, spot.durationsMs)
  for (const deal of spot.deals) {
    const start = w.open(5)
    writeDeal(w, deal)
    w.close(start)
  }
}

function encode(request: Request, trace: Trace): Uint8Array {
  const w = new Writer()
  w.text(1, request.id)
  w.int(2, request.receivedUs)
  w.bool(3, request.test)
  const start = w.open(4)
  writeScreen(w, request.screen)
  w.close(start)
  for (const spot of request.spots) {
    const start = w.open(5)
    writeSpot(w, spot)
    w.close(start)
  }
  w.packed(6, request.blockedCategories)
  for (const domain of request.blockedDomains) w.textElement(7, domain)
  w.int(16, trace.session)
  w.fixed32(17, trace.shard)
  w.text(18, trace.origin)
  return w.finish()
}

// --- Reading

const Fault = { truncated: 1, varint: 2, tag: 3, text: 4, double: 5 } as const
type Fault = keyof typeof Fault

class DecodeError extends Error {
  readonly fault: Fault

  constructor(fault: Fault) {
    super(`cannot decode: ${fault}`)
    this.fault = fault
  }
}

class Reader {
  private readonly bytes: Uint8Array
  private pos: number
  private readonly end: number

  constructor(bytes: Uint8Array, pos = 0, end = bytes.length) {
    this.bytes = bytes
    this.pos = pos
    this.end = end
  }

  hasMore(): boolean {
    return this.pos < this.end
  }

  tag(): number {
    const tag = this.varint()
    if (tag < 8) throw new DecodeError('tag')
    return tag
  }

  varint(): number {
    let value = 0
    let scale = 1
    for (let n = 0; n < MAX_VARINT_SIZE; n++) {
      const byte = this.bytes[this.take(1)]!
      value += (byte & 127) * scale
      if (byte < 128) {
        if (value > Number.MAX_SAFE_INTEGER) break
        return value
      }
      scale *= 128
    }
    throw new DecodeError('varint')
  }

  signed(): number {
    const n = this.varint()
    return n % 2 === 0 ? n / 2 : -(n + 1) / 2
  }

  bool(): boolean {
    return this.varint() !== 0
  }

  double(): number {
    const start = this.take(8)
    for (let n = 0; n < 8; n++) scratch.setUint8(n, this.bytes[start + n]!)
    const x = scratch.getFloat64(0, true)
    if (!Number.isFinite(x)) throw new DecodeError('double')
    return x
  }

  nested(): Reader {
    const start = this.take(this.varint())
    return new Reader(this.bytes, start, this.pos)
  }

  blob(): Uint8Array {
    const start = this.take(this.varint())
    return this.bytes.slice(start, this.pos)
  }

  text(): string {
    let at = this.take(this.varint())
    const codes: number[] = []
    while (at < this.pos) {
      const lead = this.bytes[at++]!
      if (lead < 0x80) {
        codes.push(lead)
        continue
      }
      if (lead < 0xc2 || lead > 0xf4) throw new DecodeError('text')
      const more = lead < 0xe0 ? 1 : lead < 0xf0 ? 2 : 3
      let code = lead & (0x3f >> more)
      for (let n = 0; n < more; n++) {
        const next = at < this.pos ? this.bytes[at++]! : 0
        if ((next & 0xc0) !== 0x80) throw new DecodeError('text')
        code = (code << 6) | (next & 63)
      }
      const least = more === 3 ? 0x10000 : more === 2 ? 0x800 : 0x80
      if (code < least || code > 0x10ffff || (code >= 0xd800 && code < 0xe000)) throw new DecodeError('text')
      codes.push(code)
    }
    return String.fromCodePoint(...codes)
  }

  /** Appends a packed list. */
  packed(numbers: number[]): void {
    const list = this.nested()
    while (list.hasMore()) numbers.push(list.varint())
  }

  skip(tag: number): void {
    switch (tag & 7) {
      case VARINT:
        this.varint()
        break
      case FIXED64:
        this.take(8)
        break
      case BYTES:
        this.take(this.varint())
        break
      case FIXED32:
        this.take(4)
        break
      default:
        throw new DecodeError('tag')
    }
  }

  /** Steps over `size` bytes and returns where they start. */
  private take(size: number): number {
    const start = this.pos
    if (size > this.end - start) throw new DecodeError('truncated')
    this.pos += size
    return start
  }
}

function emptyScreen(): Screen {
  return { code: '', place: '', latMicro: 0, lonMicro: 0, width: 0, height: 0, token: new Uint8Array() }
}

function readScreen(r: Reader): Screen {
  const screen = emptyScreen()
  while (r.hasMore()) {
    const tag = r.tag()
    switch (tag) {
      case (1 << 3) | BYTES:
        screen.code = r.text()
        break
      case (2 << 3) | BYTES:
        screen.place = r.text()
        break
      case (3 << 3) | VARINT:
        screen.latMicro = r.signed()
        break
      case (4 << 3) | VARINT:
        screen.lonMicro = r.signed()
        break
      case (5 << 3) | VARINT:
        screen.width = r.varint()
        break
      case (6 << 3) | VARINT:
        screen.height = r.varint()
        break
      case (7 << 3) | BYTES:
        screen.token = r.blob()
        break
      default:
        r.skip(tag)
    }
  }
  return screen
}

function readDeal(r: Reader): Deal {
  const deal: Deal = { id: '', price: 0, balanceMicros: 0 }
  while (r.hasMore()) {
    const tag = r.tag()
    switch (tag) {
      case (1 << 3) | BYTES:
        deal.id = r.text()
        break
      case (2 << 3) | FIXED64:
        deal.price = r.double()
        break
      case (3 << 3) | VARINT:
        deal.balanceMicros = r.signed()
        break
      default:
        r.skip(tag)
    }
  }
  return deal
}

function readSpot(r: Reader): Spot {
  const spot: Spot = { id: 0, floor: 0, impressions: 0, durationsMs: [], deals: [] }
  while (r.hasMore()) {
    const tag = r.tag()
    switch (tag) {
      case (1 << 3) | VARINT:
        spot.id = r.varint()
        break
      case (2 << 3) | FIXED64:
        spot.floor = r.double()
        break
      case (3 << 3) | FIXED64:
        spot.impressions = r.double()
        break
      case (4 << 3) | BYTES:
        r.packed(spot.durationsMs)
        break
      case (5 << 3) | BYTES:
        spot.deals.push(readDeal(r.nested()))
        break
      default:
        r.skip(tag)
    }
  }
  return spot
}

function decode(bytes: Uint8Array): Request {
  const r = new Reader(bytes)
  const request: Request = {
    id: '',
    receivedUs: 0,
    test: false,
    screen: emptyScreen(),
    spots: [],
    blockedCategories: [],
    blockedDomains: [],
  }
  while (r.hasMore()) {
    const tag = r.tag()
    switch (tag) {
      case (1 << 3) | BYTES:
        request.id = r.text()
        break
      case (2 << 3) | VARINT:
        request.receivedUs = r.varint()
        break
      case (3 << 3) | VARINT:
        request.test = r.bool()
        break
      case (4 << 3) | BYTES:
        request.screen = readScreen(r.nested())
        break
      case (5 << 3) | BYTES:
        request.spots.push(readSpot(r.nested()))
        break
      case (6 << 3) | BYTES:
        r.packed(request.blockedCategories)
        break
      case (7 << 3) | BYTES:
        request.blockedDomains.push(r.text())
        break
      default:
        r.skip(tag)
    }
  }
  return request
}

/** The request, or the number of the fault. */
function tryDecode(bytes: Uint8Array): Request | number {
  try {
    return decode(bytes)
  } catch (error) {
    if (error instanceof DecodeError) return Fault[error.fault]
    throw error
  }
}

// --- The requests

function repeat<T>(count: number, make: (n: number) => T): T[] {
  return Array.from({ length: count }, (_, n) => make(n))
}

function hex(n: number): string {
  return n.toString(16).padStart(8, '0')
}

function makeSpot(rng: Rng, id: number): Spot {
  return {
    id,
    floor: rng.below(2000) / 100,
    impressions: 1 + rng.float() * 40,
    durationsMs: repeat(1 + rng.below(4), () => 1000 * (5 + rng.below(26))),
    deals: repeat(rng.below(4), () => ({
      id: `deal-${rng.below(100_000)}`,
      price: rng.below(5000) / 100,
      balanceMicros: Math.floor((rng.float() - 0.5) * 2 ** 50),
    })),
  }
}

function makeRequest(rng: Rng, screen: PoolScreen): Request {
  return {
    id: `${hex(rng.next())}-${hex(rng.next())}`,
    receivedUs: 0,
    test: rng.below(10) === 0,
    screen: {
      code: screen.code,
      place: PLACES[rng.below(PLACES.length)]!,
      latMicro: Math.floor(screen.lat * 1_000_000),
      lonMicro: Math.floor(screen.lon * 1_000_000),
      width: screen.width,
      height: screen.height,
      token: Uint8Array.from({ length: 16 }, () => rng.below(256)),
    },
    spots: repeat(1 + rng.below(3), (n) => makeSpot(rng, n + 1)),
    blockedCategories: repeat(rng.below(20), () => rng.below(1000)),
    blockedDomains: repeat(rng.below(6), () => `brand${rng.below(500)}.example`),
  }
}

function makeTrace(rng: Rng): Trace {
  return { session: Math.floor(rng.float() * 2 ** 52), shard: rng.below(64), origin: `edge-${rng.below(40)}` }
}

function hashRequest(hash: Hash, request: Request, withText: boolean): void {
  const { screen } = request
  hash.addFloat(request.receivedUs)
  hash.add(request.test ? 1 : 0)
  for (const n of [screen.latMicro, screen.lonMicro, screen.width, screen.height]) hash.add(n)
  hash.add(request.spots.length)
  for (const spot of request.spots) {
    hash.add(spot.id)
    hash.addFloat(spot.floor)
    hash.addFloat(spot.impressions)
    hash.add(spot.durationsMs.length)
    for (const duration of spot.durationsMs) hash.add(duration)
    hash.add(spot.deals.length)
    for (const deal of spot.deals) {
      hash.addFloat(deal.price)
      hash.addFloat(deal.balanceMicros)
      if (withText) hash.addString(deal.id)
    }
  }
  hash.add(request.blockedCategories.length)
  for (const category of request.blockedCategories) hash.add(category)
  hash.add(request.blockedDomains.length)
  if (withText) {
    for (const text of [request.id, screen.code, screen.place, ...request.blockedDomains]) hash.addString(text)
    hash.addBytes(screen.token)
  }
}

const setup = new Rng(1)
const inputs = makePool(REQUESTS, 1).map((screen) => ({ request: makeRequest(setup, screen), trace: makeTrace(setup) }))

run((i) => {
  const rng = new Rng(i)
  const start = rng.below(REQUESTS)
  const hash = new Hash()
  for (let k = 0; k < PER_ITERATION; k++) {
    const { request, trace } = inputs[(start + k) % REQUESTS]!
    request.receivedUs = NOW_US + 60_000_000 * i + 1000 * k
    const bytes = encode(request, trace)
    hash.add(bytes.length)
    if (k % 32 === 31) {
      const at = rng.below(bytes.length)
      bytes[at] = rng.below(256)
    }
    const decoded = tryDecode(bytes)
    if (typeof decoded === 'number') {
      hash.add(decoded)
      continue
    }
    hash.add(0)
    hashRequest(hash, decoded, i % 8 === 7)
  }
  return hash.value
})
