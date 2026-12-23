import type { Rng } from '../../lib/ts/bench.ts'

const NAMES = ['total', 'count', 'index', 'value', 'width', 'height', 'price', 'share', 'offset', 'limit', 'slot', 'weight', 'rate', 'floor', 'hours', 'plays', 'score', 'ratio', 'step', 'start', 'end', 'size', 'gap', 'bonus']
const VERBS = ['merge', 'pick', 'measure', 'spread', 'trim', 'rank', 'fill', 'balance']
const NOUNS = ['Slots', 'Screens', 'Rates', 'Flights', 'Loops', 'Budgets']
const OPERATORS = ['+', '-', '*', '%', '+', '-']

/** Lines of source text. */
type Lines = string[]

function pick<T>(rng: Rng, from: readonly T[]): T {
  return from[rng.below(from.length)]!
}

function list<T>(length: number, make: (index: number) => T): T[] {
  return Array.from({ length }, (_, index) => make(index))
}

function nest(lines: Lines): Lines {
  return lines.map((line) => `  ${line}`)
}

function newName(rng: Rng, taken: readonly string[]): string {
  let name = pick(rng, NAMES)
  while (taken.includes(name)) name = `${pick(rng, NAMES)}${rng.below(100)}`
  return name
}

/** An expression with a number for its value. It uses the variables in `visible`, which are all numbers. */
function expression(rng: Rng, visible: readonly string[], depth = 0): string {
  const inner = () => expression(rng, visible, depth + 1)
  switch (depth > 2 ? rng.below(3) : rng.below(9)) {
    case 0:
      return String(1 + rng.below(100))
    case 1:
    case 2:
      return pick(rng, visible)
    case 3:
      return `clamp(${inner()}, ${rng.below(10)}, ${10 + rng.below(100)})`
    case 4:
      return `(${inner()} > ${inner()} ? ${inner()} : ${inner()})`
    case 5:
      return `Math.max(${inner()}, -${pick(rng, visible)})`
    default:
      return `(${inner()} ${pick(rng, OPERATORS)} ${inner()})`
  }
}

/**
 * One statement, or a few that belong together. The numbers they declare are added to `visible`. Only parameters and
 * loop variables may hide an older name: a `const` that did would make earlier uses in its block fail.
 */
function statement(rng: Rng, visible: string[], depth: number): Lines {
  const use = (more: string[] = []) => expression(rng, [...visible, ...more])
  const block = (more: string[] = []) => nest(statements(rng, [...visible, ...more], depth + 1, 1 + rng.below(3)))
  const declare = () => {
    const name = newName(rng, visible)
    visible.push(name)
    return name
  }
  const init = use()
  switch (depth > 2 ? rng.below(4) : rng.below(12)) {
    case 0:
    case 1:
      return [`const ${declare()} = ${init};`]
    case 2: {
      const second = use()
      const [name, other] = [declare(), declare()]
      return [`const { ${name}, slots: ${other} = 3 } = { slots: ${init}, ${name}: ${second} };`]
    }
    case 3: {
      const second = use()
      return [`const [${declare()}, ${declare()} = 1] = [${init}, ${second}];`]
    }
    case 4: {
      const box = `box${visible.length}`
      const [name, other] = [pick(rng, visible), pick(rng, visible)]
      return [
        `const ${box} = { ${name}, other: ${other}, area(by) { return this.other * by; } };`,
        `const ${declare()} = ${box}.${name} + ${box}?.area(${init});`,
      ]
    }
    case 5: {
      const item = pick(rng, NAMES)
      const items = [init, use(), use()].join(', ')
      const body = use([item, 'at'])
      return [`const ${declare()} = [${items}].map((${item}, at) => ${body}).reduce((sum, next) => sum + next, 0);`]
    }
    case 6: {
      const result = declare()
      const n = newName(rng, [result])
      return [`let ${result} = ${init};`, `for (let ${n} = 0; ${n} < ${2 + rng.below(4)}; ${n}++) {`, ...block([n]), `  ${result} += ${use([n])};`, '}']
    }
    case 7: {
      const items = [use(), use()].join(', ')
      const result = declare()
      const item = newName(rng, visible)
      return [`let ${result} = ${init};`, `for (const ${item} of [${items}]) {`, `  if (${item} === ${result}) continue;`, `  ${result} -= ${use([item])};`, '}']
    }
    case 8: {
      const result = declare()
      return [
        `let ${result} = ${init};`,
        `if (${use()} < ${use()}) {`,
        ...block(),
        `  ${result} = ${use()};`,
        `} else if (${use()} >= 7) {`,
        `  ${result} *= 2;`,
        '}',
      ]
    }
    case 9: {
      const result = declare()
      return [
        `let ${result} = ${init};`,
        'try {',
        `  if (${use()} > ${use()}) throw new RangeError(\`${result} is \${${result}}, not "\${${use()}}"\`);`,
        '} catch (problem) {',
        `  ${result} = problem.message.length + ${use()};`,
        '}',
      ]
    }
    case 10: {
      const result = declare()
      const cases = list(3, (n) => [`case ${n}:`, `  ${result} = ${use()};`, '  break;'])
      return [`let ${result} = 0; // set below`, `switch (Math.abs(${init}) % 4) {`, ...nest([...cases.flat(), 'default:', `  ${result} = ${use()};`]), '}']
    }
    default: {
      const helper = `${pick(rng, VERBS)}Part${visible.length}`
      const [parameter, extra] = [pick(rng, NAMES), `extra${visible.length}`]
      return [
        `function ${helper}(${parameter}, ${extra} = ${pick(rng, visible)}) {`,
        ...block([parameter, extra]),
        `  return ${use([parameter, extra])};`,
        '}',
        `const ${declare()} = ${helper}(${init}) + ${helper}(2, 3);`,
      ]
    }
  }
}

function statements(rng: Rng, visible: string[], depth: number, length: number): Lines {
  return list(length, () => statement(rng, visible, depth)).flat()
}

function makeFunction(rng: Rng, name: string, earlier: string | undefined): Lines {
  const visible: string[] = []
  for (let n = 0; n < 4; n++) visible.push(newName(rng, visible))
  const [first, second, third, fourth] = visible
  const parameters = `(${first}, ${second} = ${rng.below(50)}, { ${third} = 5, inner: ${fourth} = ${rng.below(9)} } = {})`
  const body = nest(statements(rng, visible, 0, 4 + rng.below(5)))
  const call = earlier === undefined ? '' : ` + ${earlier}(${expression(rng, visible)})`
  const result = `  return ${expression(rng, visible)}${call};`
  return rng.below(3) === 0
    ? [`export const ${name} = ${parameters} => {`, ...body, result, '};']
    : ['/** Made up. */', `export function ${name}${parameters} {`, ...body, result, '}']
}

function makeClass(rng: Rng, name: string): Lines {
  const [first, second] = [pick(rng, NAMES.slice(0, 12)), pick(rng, NAMES.slice(12))]
  const visible = [first, second]
  return [
    `export class ${name} {`,
    '  static made = 0;',
    `  #sum = ${rng.below(10)};`,
    `  constructor(${first}, ${second} = ${1 + rng.below(9)}) {`,
    `    this.${first} = ${first};`,
    `    this.${second} = ${second};`,
    `    ${name}.made++;`,
    '  }',
    `  get sum() { return this.#sum + this.${first}; }`,
    '  add(...values) {',
    `    const { ${first}, ${second} } = this;`,
    `    for (const value of values) this.#sum += value * ${second};`,
    ...nest(nest(statements(rng, visible, 1, 3))),
    `    this.#sum += ${expression(rng, visible)};`,
    '    return this;',
    '  }',
    '}',
  ]
}

/** The source of a valid module that nobody would want. It exports functions of numbers, and classes. */
export function makeModule(rng: Rng): string {
  const parts = [["import { clamp } from './maths.js';", `const LIMITS = { low: ${rng.below(10)}, high: ${50 + rng.below(50)} };`]]
  let earlier: string | undefined
  for (let n = 0; n < 9; n++) {
    if (n % 4 === 3) {
      parts.push(makeClass(rng, `${pick(rng, NOUNS)}${n}`))
      continue
    }
    const name = `${pick(rng, VERBS)}${pick(rng, NOUNS)}${n}`
    parts.push(makeFunction(rng, name, earlier))
    earlier = name
  }
  parts.push(['export const describe = (value) => `${value ?? LIMITS.low} of ${LIMITS?.high}`.replace(/[0-9]+/g, (digits) => digits.length);'])
  return `${parts.map((lines) => lines.join('\n')).join('\n\n')}\n`
}
