import { Rng } from '../../lib/ts/bench.ts'

const LINES = 3000
const WORDS = [
  'screen', 'loop', 'slot', 'region', 'street', 'floor', 'price', 'window', 'hour', 'day', 'list', 'map',
  'when', 'then', 'else', 'return', 'set', 'get', 'from', 'to', 'count', 'limit', 'first', 'last',
]

function drawLine(rng: Rng): string {
  const indent = '  '.repeat(rng.below(4))
  const kind = rng.below(10)
  if (kind === 0) return ''
  if (kind === 1) return `${indent}}`
  const words = Array.from({ length: 2 + rng.below(6) }, () => WORDS[rng.below(WORDS.length)]!)
  return indent + words.join(' ')
}

export function makeDocument(seed: number): string {
  const rng = new Rng(seed)
  return Array.from({ length: LINES }, () => drawLine(rng)).join('\n')
}

export function revise(rng: Rng, text: string): string {
  const lines = text.split('\n')
  const revised: string[] = []
  for (let at = 0; at < lines.length; at++) {
    const fate = rng.below(100)
    if (fate < 3) continue
    if (fate === 9) {
      at += rng.below(20)
      continue
    }
    const fresh = fate < 9 ? 1 : fate === 10 ? 1 + rng.below(20) : 0
    for (let n = 0; n < fresh; n++) revised.push(drawLine(rng))
    if (fate >= 6) revised.push(lines[at]!)
  }
  return revised.join('\n')
}
