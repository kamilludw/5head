import { Rng } from '../../lib/ts/bench.ts'

export const LOG_SIZE = 5_242_880
export const TEXT_SIZE = 4_194_304
export const BLOCK_SIZE = 262_144

function digits(n: number, width: number): string {
  return String(n).padStart(width, '0')
}

function makeTime(ms: number): string {
  const seconds = Math.floor(ms / 1000)
  const minutes = Math.floor(seconds / 60)
  const hours = Math.floor(minutes / 60)
  const date = `2026-10-${digits(5 + Math.floor(hours / 24), 2)}`
  return `${date}T${digits(hours % 24, 2)}:${digits(minutes % 60, 2)}:${digits(seconds % 60, 2)}.${digits(ms % 1000, 3)}Z`
}

function makeEvent(rng: Rng): string {
  const kind = rng.below(10)
  const screen = `SCR-${digits(1 + rng.below(3000), 6)}`
  if (kind < 6) {
    const campaign = digits(1 + rng.below(80), 3)
    const shown = 7800 + rng.below(8) * 1000 + rng.below(400)
    return `INFO player ${screen} played cmp-${campaign} for ${shown} ms, loaded in ${20 + rng.below(300)} ms`
  }
  if (kind === 6) return `WARN player ${screen} skipped cmp-${digits(1 + rng.below(80), 3)}: creative is not in the cache`
  if (kind === 7) return `ERROR network ${screen} lost its connection for ${rng.below(90_000)} ms, retry ${1 + rng.below(5)}`
  const files = 1 + rng.below(40)
  const size = rng.next()
  return `INFO sync ${screen} fetched ${files} files, ${size} bytes, etag ${rng.next().toString(16).padStart(8, '0')}`
}

export function makeLog(): Uint8Array {
  const rng = new Rng(1)
  const lines: string[] = []
  let time = 0
  for (let size = 0; size < LOG_SIZE; ) {
    time += rng.below(400)
    const line = `${makeTime(time)} ${makeEvent(rng)}\n`
    lines.push(line)
    size += line.length
  }
  return new TextEncoder().encode(lines.join('')).subarray(0, LOG_SIZE)
}
