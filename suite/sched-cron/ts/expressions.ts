import type { Rng } from '../../lib/ts/bench.ts'

const DAMAGE = '?x-/,*9 '

type Field = { min: number; max: number; names: string[] }

const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
const WEEKDAYS = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT']
export const FIELDS: Field[] = [
  { min: 0, max: 59, names: [] },
  { min: 0, max: 23, names: [] },
  { min: 1, max: 31, names: [] },
  { min: 1, max: 12, names: MONTHS },
  { min: 0, max: 7, names: WEEKDAYS },
]

function drawField(rng: Rng, { min, max, names }: Field): string {
  const kind = rng.below(8)
  const named = rng.below(2) === 0
  const drawValue = () => min + rng.below(max - min + 1)
  const write = (value: number) => (named ? names[value - min] : undefined) ?? String(value)
  if (kind < 3) return '*'
  if (kind === 3) return `*/${2 + rng.below(14)}`
  if (kind === 4) return `${write(drawValue())}/${2 + rng.below(6)}`
  const items = Array.from({ length: 1 + rng.below(3) }, () => {
    const shape = rng.below(4)
    const a = drawValue()
    if (shape < 2) return write(a)
    const b = drawValue()
    const range = `${write(Math.min(a, b))}-${write(Math.max(a, b))}`
    return shape === 2 ? range : `${range}/${2 + rng.below(6)}`
  })
  return items.join(',')
}

export function drawExpression(rng: Rng): string {
  let text = FIELDS.map((field) => drawField(rng, field)).join(' ')
  if (rng.below(4) === 0) text = text.toLowerCase()
  if (rng.below(12) === 0) {
    const at = rng.below(text.length)
    text = text.slice(0, at) + DAMAGE[rng.below(DAMAGE.length)]! + text.slice(at + 1)
  }
  return text
}
