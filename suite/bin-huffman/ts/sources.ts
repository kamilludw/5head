import { Rng } from '../../lib/ts/bench.ts'

export const SOURCE_SIZE = 524_288
export const BLOCKS = 48
export const MIN_BLOCK = 32_768
export const BLOCK_SPREAD = 65_537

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
export const sources = [
  makeText(setup),
  Uint8Array.from({ length: SOURCE_SIZE }, () => makeResidual(setup)),
  Uint8Array.from({ length: SOURCE_SIZE }, () => makeHexDigit(setup)),
  makeMask(setup),
]
