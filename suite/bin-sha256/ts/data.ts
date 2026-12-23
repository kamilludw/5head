import { Rng } from '../../lib/ts/bench.ts'

const DATA_SIZE = 1_048_576
export const DIGESTS = 2000
export const LENGTH_LIMITS = [64, 512, 4096, 16_384]

export function makeData(): Uint8Array {
  const rng = new Rng(1)
  return Uint8Array.from({ length: DATA_SIZE }, () => rng.next() >>> 24)
}

export function drawSlice(rng: Rng, data: Uint8Array, length: number): Uint8Array {
  const from = rng.below(data.length - length)
  return data.subarray(from, from + length)
}
