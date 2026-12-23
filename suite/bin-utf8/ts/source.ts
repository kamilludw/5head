import { Rng } from '../../lib/ts/bench.ts'
import { writeUtf8 } from './utf.ts'

export const SOURCE = 12_000_000
export const WINDOW = 4_000_000

function drawRun(rng: Rng): number[] {
  const draw = (length: number, next: () => number) => Array.from({ length }, next)
  const kind = rng.below(20)
  if (kind < 12) return draw(4 + rng.below(12), () => 0x20 + rng.below(95))
  if (kind < 16) return draw(1 + rng.below(4), () => 0x80 + rng.below(0x780))
  if (kind < 19) {
    return draw(1 + rng.below(6), () => {
      const codePoint = 0x800 + rng.below(0xf000)
      return codePoint < 0xd800 ? codePoint : codePoint + 0x800
    })
  }
  return draw(1 + rng.below(3), () => 0x10000 + rng.below(0x100000))
}

function drawDamage(rng: Rng): number[] {
  const next = () => 0x80 + rng.below(64)
  switch (rng.below(8)) {
    case 0:
      return [next()]
    case 1:
      return [0xe1, next()]
    case 2:
      return [0xf1, next(), next()]
    case 3:
      return [0xc0, next()]
    case 4:
      return [0xe0, 0x80 + rng.below(32), next()]
    case 5:
      return [0xed, 0xa0 + rng.below(32), next()]
    case 6:
      return [0xf4, 0x90 + rng.below(48), next(), next()]
    default:
      return [0xf5 + rng.below(11)]
  }
}

export function makeSource(rng: Rng): Uint8Array {
  // A run has at most 18 bytes, its damage 4.
  const bytes = new Uint8Array(SOURCE + 32)
  let end = 0
  while (end < SOURCE) {
    for (const codePoint of drawRun(rng)) end = writeUtf8(bytes, end, codePoint)
    if (rng.below(8) === 0) {
      for (const byte of drawDamage(rng)) bytes[end++] = byte
    }
  }
  return bytes.subarray(0, end)
}
