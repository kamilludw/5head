import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makePool } from '../../lib/ts/pool.ts'
import { type Deal, NOW_US, PER_ITERATION, REQUESTS, type Request, type Screen, type Spot, type Trace, emptyScreen, hashRequest, makeRequest, makeTrace } from '../ts/requests.ts'
import { BYTES, DecodeError, FIXED32, FIXED64, Fault, MAX_VARINT_SIZE, VARINT } from '../ts/wire.ts'

const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true })

// --- Writing

class Writer {
  private bytes = Buffer.allocUnsafe(512)
  private pos = 0

  finish(): Buffer {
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
    this.pos = this.bytes.writeDoubleLE(x, this.pos)
  }

  fixed32(field: number, n: number): void {
    if (n === 0) return
    this.varint((field << 3) | FIXED32)
    this.reserve(4)
    this.pos = this.bytes.writeUInt32LE(n, this.pos)
  }

  text(field: number, text: string): void {
    if (text !== '') this.textElement(field, text)
  }

  /** Written even if empty. */
  textElement(field: number, text: string): void {
    const start = this.open(field)
    this.reserve(3 * text.length)
    this.pos += this.bytes.write(text, this.pos)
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

  private reserve(size: number): void {
    if (this.pos + size <= this.bytes.length) return
    const bigger = Buffer.allocUnsafe(Math.max(2 * this.bytes.length, this.pos + size))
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

function encode(request: Request, trace: Trace): Buffer {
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

class Reader {
  private readonly bytes: Buffer
  private pos: number
  private readonly end: number

  constructor(bytes: Buffer, pos = 0, end = bytes.length) {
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
    const x = this.bytes.readDoubleLE(this.take(8))
    if (!Number.isFinite(x)) throw new DecodeError('double')
    return x
  }

  nested(): Reader {
    const start = this.take(this.varint())
    return new Reader(this.bytes, start, this.pos)
  }

  /** A copy; `Buffer.slice` would share the bytes. */
  blob(): Uint8Array {
    const start = this.take(this.varint())
    return Buffer.from(this.bytes.subarray(start, this.pos))
  }

  text(): string {
    const start = this.take(this.varint())
    try {
      return decoder.decode(this.bytes.subarray(start, this.pos))
    } catch {
      throw new DecodeError('text')
    }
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

function decode(bytes: Buffer): Request {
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
function tryDecode(bytes: Buffer): Request | number {
  try {
    return decode(bytes)
  } catch (error) {
    if (error instanceof DecodeError) return Fault[error.fault]
    throw error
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
