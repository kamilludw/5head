import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { drawExpression } from '../ts/expressions.ts'

const EXPRESSIONS = 6_000
const INSTANTS = 6
const FIRES = 5
const LAST_INSTANT = 60_000_000
const MS_PER_MINUTE = 60_000
const UTC = { tz: 'UTC' }
const INVALID = -1

function isValid(expression: string): boolean {
  try {
    Bun.cron.parse(expression, 0, UTC)
    return true
  } catch (error) {
    if (!(error instanceof TypeError)) throw error
    return false
  }
}

/** In minutes, like `after`. */
function nextFire(expression: string, after: number): number | undefined {
  const date = Bun.cron.parse(expression, after * MS_PER_MINUTE, UTC)
  return date === null ? undefined : date.getTime() / MS_PER_MINUTE
}

function hashFires(hash: Hash, rng: Rng, expression: string): void {
  for (let n = 0; n < INSTANTS; n++) {
    let minute: number | undefined = rng.below(LAST_INSTANT)
    for (let fire = 0; fire < FIRES && minute !== undefined; fire++) {
      minute = nextFire(expression, minute)
      hash.add(minute ?? 0)
    }
  }
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < EXPRESSIONS; n++) {
    const expression = drawExpression(rng)
    if (isValid(expression)) hashFires(hash, rng, expression)
    else hash.add(INVALID)
  }
  return hash.value
})
