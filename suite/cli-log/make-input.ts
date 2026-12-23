// Writes the log that cli-log summarises. Usage, from the repository: bun suite/cli-log/make-input.ts
import { mkdirSync, writeFileSync } from 'node:fs'
import { Rng } from '../lib/ts/bench.ts'

const LINES = 200_000
const DAY_MS = 86_400_000

const rng = new Rng(1)

function makeLine(n: number): string {
  const time = new Date(Date.UTC(2026, 9, 5) + Math.floor((n * DAY_MS) / LINES) + rng.below(DAY_MS / LINES)).toISOString()
  const u = rng.float()
  const screen = `SCR-${String(1 + Math.floor(u * u * 900)).padStart(6, '0')}`
  const v = rng.float()
  const campaign = `cmp-${String(1 + Math.floor(v * v * 80)).padStart(3, '0')}`
  const chance = rng.below(100)
  const status = chance < 96 ? 'ok' : chance < 98 ? 'failed' : 'skipped'
  const shown = status === 'ok' ? 7800 + rng.below(8) * 1000 + rng.below(400) : 0
  const load = 20 + rng.below(120) + (rng.below(12) === 0 ? rng.below(3000) : 0)
  const line = `${time} ${screen} ${campaign} ${shown} ${load} ${status}`
  return rng.below(200) === 0 ? damage(line) : line
}

function damage(line: string): string {
  switch (rng.below(5)) {
    case 0:
      return ''
    case 1:
      return line.slice(0, rng.below(line.length))
    case 2:
      return line.replace(' cmp-', '  cmp-')
    case 3:
      return line.replace(/\d+ (\w+)$/, 'NaN $1')
    default:
      return line.replace(/\w+$/, 'unknown')
  }
}

mkdirSync('out/cli-log', { recursive: true })
writeFileSync('out/cli-log/input.log', Array.from({ length: LINES }, (_, n) => `${makeLine(n)}\n`).join(''))
