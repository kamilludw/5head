import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { BLOCK_SIZE, LOG_SIZE, TEXT_SIZE, makeLog } from './log.ts'

const TABLE_BITS = 14
const MIN_MATCH = 4
const MAX_OFFSET = 65_535
/** The format wants the end of a block free of matches. */
const LAST_MATCH_START = 12
const LAST_LITERALS = 5

// --- Compressing

class Packer {
  private readonly bytes: Uint8Array
  private size = 0

  constructor(inputSize: number) {
    this.bytes = new Uint8Array(inputSize + Math.floor(inputSize / 255) + 16)
  }

  addSequence(input: Uint8Array, from: number, to: number, offset: number, matchLength: number): void {
    const extra = matchLength - MIN_MATCH
    this.addLiterals(input, from, to, Math.min(extra, 15))
    this.bytes[this.size++] = offset
    this.bytes[this.size++] = offset >>> 8
    if (extra >= 15) this.addLength(extra - 15)
  }

  addLiterals(input: Uint8Array, from: number, to: number, matchNibble: number): void {
    const count = to - from
    this.bytes[this.size++] = (Math.min(count, 15) << 4) | matchNibble
    if (count >= 15) this.addLength(count - 15)
    for (let pos = from; pos < to; pos++) this.bytes[this.size++] = input[pos]!
  }

  finish(): Uint8Array {
    return this.bytes.subarray(0, this.size)
  }

  private addLength(length: number): void {
    let rest = length
    for (; rest >= 255; rest -= 255) this.bytes[this.size++] = 255
    this.bytes[this.size++] = rest
  }
}

function readWord(bytes: Uint8Array, at: number): number {
  return bytes[at]! | (bytes[at + 1]! << 8) | (bytes[at + 2]! << 16) | (bytes[at + 3]! << 24)
}

function compress(input: Uint8Array): Uint8Array {
  const table = new Int32Array(1 << TABLE_BITS).fill(-1)
  const packer = new Packer(input.length)
  let literals = 0
  let pos = 0
  while (pos + LAST_MATCH_START <= input.length) {
    const word = readWord(input, pos)
    const slot = Math.imul(word, 2654435761) >>> (32 - TABLE_BITS)
    const candidate = table[slot]!
    table[slot] = pos
    if (candidate < 0 || pos - candidate > MAX_OFFSET || readWord(input, candidate) !== word) {
      pos++
      continue
    }
    let end = pos + MIN_MATCH
    const offset = pos - candidate
    while (end + LAST_LITERALS < input.length && input[end] === input[end - offset]) end++
    packer.addSequence(input, literals, pos, offset, end - pos)
    pos = end
    literals = end
  }
  packer.addLiterals(input, literals, input.length, 0)
  return packer.finish()
}

// --- Decompressing

class Reader {
  readonly bytes: Uint8Array
  pos = 0

  constructor(bytes: Uint8Array) {
    this.bytes = bytes
  }

  byte(): number {
    return this.bytes[this.pos++]!
  }

  /** A length that starts with four bits of the token. */
  length(nibble: number): number {
    let length = nibble
    if (nibble < 15) return length
    for (;;) {
      const byte = this.byte()
      length += byte
      if (byte < 255) return length
    }
  }
}

function decompress(packed: Uint8Array, originalSize: number): Uint8Array {
  const reader = new Reader(packed)
  const output = new Uint8Array(originalSize)
  let size = 0
  for (;;) {
    const token = reader.byte()
    const literals = reader.length(token >>> 4)
    for (let n = 0; n < literals; n++) output[size++] = reader.byte()
    if (reader.pos === packed.length) return output
    const low = reader.byte()
    const offset = low | (reader.byte() << 8)
    const end = size + MIN_MATCH + reader.length(token & 15)
    for (; size < end; size++) output[size] = output[size - offset]!
  }
}

function equal(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false
  for (let n = 0; n < a.length; n++) if (a[n] !== b[n]) return false
  return true
}

const log = makeLog()

run((i) => {
  const start = new Rng(i).below(LOG_SIZE - TEXT_SIZE + 1)
  const hash = new Hash()
  for (let from = start; from < start + TEXT_SIZE; from += BLOCK_SIZE) {
    const block = log.subarray(from, from + BLOCK_SIZE)
    const packed = compress(block)
    if (!equal(decompress(packed, block.length), block)) throw new Error(`the block at ${from} did not survive`)
    if (i % 8 === 7) hash.addBytes(packed)
    else hash.add(packed.length)
  }
  return hash.value
})
