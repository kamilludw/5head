import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const CHAINS = 500
const PRICES = 2000

/** From a price to a price, in cents. */
type Rule = (price: number) => number

function scale(factor: number): Rule {
  return (price) => price * factor
}

function add(amount: number): Rule {
  return (price) => price + amount
}

function clamp(low: number, high: number): Rule {
  return (price) => Math.min(Math.max(price, low), high)
}

function roundTo(step: number): Rule {
  return (price) => Math.floor(price / step + 0.5) * step
}

function when(threshold: number, above: Rule, below: Rule): Rule {
  return (price) => (price >= threshold ? above(price) : below(price))
}

function everyNth(n: number, rule: Rule): Rule {
  let calls = 0
  return (price) => {
    calls++
    return calls % n === 0 ? rule(price) : price
  }
}

/** Pulls each price towards the mean of all it has seen. */
function towardsMean(weight: number): Rule {
  let count = 0
  let mean = 0
  return (price) => {
    count++
    mean += (price - mean) / count
    return price + (mean - price) * weight
  }
}

function compose(first: Rule, second: Rule): Rule {
  return (price) => second(first(price))
}

function drawSimpleRule(rng: Rng): Rule {
  switch (rng.below(4)) {
    case 0:
      return scale(0.8 + rng.float() * 0.4)
    case 1:
      return add((rng.float() - 0.4) * 200)
    case 2: {
      const low = 50 + rng.float() * 400
      return clamp(low, low + 200 + rng.float() * 1500)
    }
    default:
      return roundTo(5 * (1 + rng.below(10)))
  }
}

function drawRule(rng: Rng): Rule {
  switch (rng.below(8)) {
    case 4:
    case 5:
      return when(200 + rng.float() * 1200, drawSimpleRule(rng), drawSimpleRule(rng))
    case 6:
      return everyNth(2 + rng.below(9), drawSimpleRule(rng))
    case 7:
      return towardsMean(rng.float() * 0.5)
    default:
      return drawSimpleRule(rng)
  }
}

function drawChain(rng: Rng): Rule {
  const rules = Array.from({ length: 3 + rng.below(6) }, () => drawRule(rng))
  return rules.reduce(compose)
}

run((i) => {
  const rng = new Rng(i)
  const chains = Array.from({ length: CHAINS }, () => ({ rule: drawChain(rng), total: 0 }))
  for (let n = 0; n < PRICES; n++) {
    const price = 50 + rng.float() * 1950
    for (const chain of chains) chain.total += chain.rule(price)
  }
  const hash = new Hash()
  for (const { total } of chains) hash.addFloat(total)
  return hash.value
})
