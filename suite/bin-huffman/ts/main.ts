import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const SOURCE_SIZE = 524_288
const BLOCKS = 48
const MIN_BLOCK = 32_768
const BLOCK_SPREAD = 65_537

const SYMBOLS = 256
const MAX_BITS = 12
const HEADER_SIZE = SYMBOLS / 2

// --- The tree

type Node = { weight: number; order: number } & (
  | { kind: 'leaf'; symbol: number }
  | { kind: 'inner'; left: Node; right: Node }
)

function isBefore(a: Node, b: Node): boolean {
  return a.weight < b.weight || (a.weight === b.weight && a.order < b.order)
}

class Heap {
  private readonly nodes: Node[] = []

  get size(): number {
    return this.nodes.length
  }

  push(node: Node): void {
    const { nodes } = this
    nodes.push(node)
    let at = nodes.length - 1
    while (at > 0) {
      const parent = (at - 1) >> 1
      if (!isBefore(nodes[at]!, nodes[parent]!)) return
      this.swap(at, parent)
      at = parent
    }
  }

  /** The heap must not be empty. */
  pop(): Node {
    const { nodes } = this
    this.swap(0, nodes.length - 1)
    const least = nodes.pop()!
    let at = 0
    for (;;) {
      let child = 2 * at + 1
      if (child >= nodes.length) return least
      if (child + 1 < nodes.length && isBefore(nodes[child + 1]!, nodes[child]!)) child++
      if (!isBefore(nodes[child]!, nodes[at]!)) return least
      this.swap(at, child)
      at = child
    }
  }

  private swap(a: number, b: number): void {
    const node = this.nodes[a]!
    this.nodes[a] = this.nodes[b]!
    this.nodes[b] = node
  }
}

function buildTree(counts: Uint32Array): Node {
  const heap = new Heap()
  for (const [symbol, weight] of counts.entries()) {
    if (weight > 0) heap.push({ kind: 'leaf', symbol, weight, order: symbol })
  }
  for (let order = SYMBOLS; heap.size > 1; order++) {
    const left = heap.pop()
    const right = heap.pop()
    heap.push({ kind: 'inner', left, right, weight: left.weight + right.weight, order })
  }
  return heap.pop()
}

function setDepths(node: Node, depth: number, depths: Uint8Array): void {
  if (node.kind === 'leaf') {
    depths[node.symbol] = Math.max(depth, 1)
    return
  }
  setDepths(node.left, depth + 1, depths)
  setDepths(node.right, depth + 1, depths)
}

function findLengths(counts: Uint32Array): Uint8Array {
  let weights = counts
  for (;;) {
    const lengths = new Uint8Array(SYMBOLS)
    setDepths(buildTree(weights), 0, lengths)
    if (lengths.every((length) => length <= MAX_BITS)) return lengths
    weights = weights.map((weight) => Math.ceil(weight / 2))
  }
}

function canonicalCodes(lengths: Uint8Array): Uint16Array {
  const codes = new Uint16Array(SYMBOLS)
  let code = 0
  for (let length = 1; length <= MAX_BITS; length++) {
    code <<= 1
    for (let symbol = 0; symbol < SYMBOLS; symbol++) {
      if (lengths[symbol] === length) codes[symbol] = code++
    }
  }
  return codes
}

// --- The bits

function encode(input: Uint8Array): Uint8Array {
  const counts = new Uint32Array(SYMBOLS)
  for (const symbol of input) counts[symbol]!++
  const lengths = findLengths(counts)
  const codes = canonicalCodes(lengths)

  let totalBits = 0
  for (let symbol = 0; symbol < SYMBOLS; symbol++) totalBits += counts[symbol]! * lengths[symbol]!
  const output = new Uint8Array(HEADER_SIZE + Math.ceil(totalBits / 8))
  for (let n = 0; n < HEADER_SIZE; n++) output[n] = (lengths[2 * n]! << 4) | lengths[2 * n + 1]!

  let size = HEADER_SIZE
  let buffer = 0
  let pending = 0
  for (const symbol of input) {
    const length = lengths[symbol]!
    buffer = (buffer << length) | codes[symbol]!
    pending += length
    while (pending >= 8) {
      pending -= 8
      output[size++] = buffer >>> pending
    }
  }
  if (pending > 0) output[size] = buffer << (8 - pending)
  return output
}

/** For every 12 bits the symbol they start with, and in the low four bits the length of its code. */
function makeTable(lengths: Uint8Array): Uint16Array {
  const table = new Uint16Array(1 << MAX_BITS)
  for (const [symbol, code] of canonicalCodes(lengths).entries()) {
    const length = lengths[symbol]!
    if (length === 0) continue
    const free = MAX_BITS - length
    table.fill((symbol << 4) | length, code << free, (code + 1) << free)
  }
  return table
}

function decode(packed: Uint8Array, originalSize: number): Uint8Array {
  const lengths = new Uint8Array(SYMBOLS)
  for (let n = 0; n < HEADER_SIZE; n++) {
    lengths[2 * n] = packed[n]! >>> 4
    lengths[2 * n + 1] = packed[n]! & 15
  }
  const table = makeTable(lengths)

  const output = new Uint8Array(originalSize)
  let pos = HEADER_SIZE
  let buffer = 0
  let pending = 0
  for (let n = 0; n < originalSize; n++) {
    while (pending < MAX_BITS) {
      const byte = pos < packed.length ? packed[pos]! : 0
      pos++
      buffer = (buffer << 8) | byte
      pending += 8
    }
    const entry = table[(buffer >>> (pending - MAX_BITS)) & ((1 << MAX_BITS) - 1)]!
    output[n] = entry >>> 4
    pending -= entry & 15
  }
  return output
}

function equal(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false
  for (let n = 0; n < a.length; n++) if (a[n] !== b[n]) return false
  return true
}

// --- The sources

function digits(n: number, width: number): string {
  return String(n).padStart(width, '0')
}

function makeText(rng: Rng): Uint8Array {
  const lines: string[] = []
  for (let size = 0; size < SOURCE_SIZE; ) {
    const time = `${digits(rng.below(24), 2)}:${digits(rng.below(60), 2)}`
    const what = `SCR-${digits(rng.below(3000), 6)} played cmp-${digits(rng.below(80), 3)}`
    const line = `${time} ${what} for ${7800 + rng.below(9000)} ms\n`
    lines.push(line)
    size += line.length
  }
  return new TextEncoder().encode(lines.join('')).subarray(0, SOURCE_SIZE)
}

/** Each group of 16 values is half as common as the one before. */
function makeResidual(rng: Rng): number {
  const group = Math.min(Math.clz32(rng.next()), 15)
  return 16 * group + rng.below(16)
}

function makeHexDigit(rng: Rng): number {
  const digit = rng.below(16)
  return digit < 10 ? 48 + digit : 87 + digit
}

function makeMask(rng: Rng): Uint8Array {
  const mask = new Uint8Array(SOURCE_SIZE)
  for (let from = 0; from < SOURCE_SIZE; ) {
    const end = from + 1 + rng.below(50_000)
    mask.fill(255 * rng.below(2), from, end)
    from = end
  }
  return mask
}

const setup = new Rng(1)
const sources = [
  makeText(setup),
  Uint8Array.from({ length: SOURCE_SIZE }, () => makeResidual(setup)),
  Uint8Array.from({ length: SOURCE_SIZE }, () => makeHexDigit(setup)),
  makeMask(setup),
]

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < BLOCKS; n++) {
    const source = sources[rng.below(sources.length)]!
    const size = MIN_BLOCK + rng.below(BLOCK_SPREAD)
    const from = rng.below(SOURCE_SIZE - size)
    const block = source.subarray(from, from + size)
    const packed = encode(block)
    if (!equal(decode(packed, size), block)) throw new Error(`block ${n} did not survive`)
    hash.addBytes(packed.subarray(0, HEADER_SIZE))
    if (i % 8 === 7) hash.addBytes(packed)
    else hash.add(packed.length)
  }
  return hash.value
})
