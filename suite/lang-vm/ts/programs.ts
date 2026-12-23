import type { Rng } from '../../lib/ts/bench.ts'
import {
  ADD, EQUAL, type Expression, type FunctionNode, LESS, MUL, SUB, type Statement, XOR, binary, num, set, variable,
} from './language.ts'

const LOOPS = 1500
const VARIABLES = ['a', 'b', 'c', 'd']
const COUNTERS = ['i', 'j']
const HELPERS = ['first', 'second']

const v = variable

function less(left: Expression, right: Expression): Expression {
  return binary(LESS, left, right)
}

function add(name: string, value: Expression): Statement {
  return set(name, binary(ADD, v(name), value))
}

/** How many primes are below `limit`, `limit - 1`, ...: `rounds` limits. */
export const PRIMES: FunctionNode[] = [
  {
    name: 'primes',
    parameters: ['limit', 'rounds'],
    body: [
      set('total', num(0)),
      {
        kind: 'while',
        condition: less(num(0), v('rounds')),
        body: [
          add('total', { kind: 'call', target: 'sieve', args: [v('limit')] }),
          add('limit', num(-1)),
          add('rounds', num(-1)),
        ],
      },
      { kind: 'return', value: v('total') },
    ],
  },
  {
    name: 'sieve',
    parameters: ['limit'],
    body: [
      set('n', num(0)),
      {
        kind: 'while',
        condition: less(v('n'), v('limit')),
        body: [{ kind: 'store', index: v('n'), value: num(0) }, add('n', num(1))],
      },
      set('count', num(0)),
      set('n', num(2)),
      {
        kind: 'while',
        condition: less(v('n'), v('limit')),
        body: [
          {
            kind: 'if',
            condition: { kind: 'not', operand: { kind: 'load', index: v('n') } },
            then: [
              add('count', num(1)),
              set('multiple', binary(MUL, v('n'), v('n'))),
              {
                kind: 'while',
                condition: less(v('multiple'), v('limit')),
                body: [{ kind: 'store', index: v('multiple'), value: num(1) }, add('multiple', v('n'))],
              },
            ],
            otherwise: [],
          },
          add('n', num(1)),
        ],
      },
      { kind: 'return', value: v('count') },
    ],
  },
]

export const FIB: FunctionNode[] = [
  {
    name: 'fib',
    parameters: ['n'],
    body: [
      {
        kind: 'if',
        condition: less(v('n'), num(2)),
        then: [{ kind: 'return', value: v('n') }],
        otherwise: [],
      },
      {
        kind: 'return',
        value: binary(
          ADD,
          { kind: 'call', target: 'fib', args: [binary(SUB, v('n'), num(1))] },
          { kind: 'call', target: 'fib', args: [binary(SUB, v('n'), num(2))] },
        ),
      },
    ],
  },
]

/** Draws expressions over `variables`; only with `calls` does it call the helpers. */
function drawExpression(rng: Rng, depth: number, variables: string[], calls: boolean): Expression {
  if (depth === 0 || rng.below(4) === 0) {
    if (rng.below(3) === 0) return num(rng.below(2000) - 1000)
    return v(variables[rng.below(variables.length)]!)
  }
  const draw = () => drawExpression(rng, depth - 1, variables, calls)
  const kind = rng.below(12)
  if (kind === 0) return { kind: 'load', index: draw() }
  if (kind === 1) return { kind: 'not', operand: draw() }
  if (kind === 2 && calls) return { kind: 'call', target: HELPERS[rng.below(2)]!, args: [draw(), draw()] }
  return binary(ADD + rng.below(EQUAL - ADD + 1), draw(), draw())
}

function drawStatements(rng: Rng, count: number, nesting: number, counters: string[]): Statement[] {
  return Array.from({ length: count }, () => drawStatement(rng, nesting, counters)).flat()
}

/** `counters` are those of the loops around. A loop is two statements. */
function drawStatement(rng: Rng, nesting: number, counters: string[]): Statement[] {
  const variables = [...VARIABLES, ...counters]
  const kind = rng.below(8)
  if (kind === 0) {
    const index = drawExpression(rng, 2, variables, true)
    return [{ kind: 'store', index, value: drawExpression(rng, 2, variables, true) }]
  }
  if (kind <= 2 && nesting < 2) {
    const condition = drawExpression(rng, 2, variables, true)
    const then = drawStatements(rng, 1 + rng.below(3), nesting + 1, counters)
    return [{ kind: 'if', condition, then, otherwise: drawStatements(rng, rng.below(3), nesting + 1, counters) }]
  }
  if (kind === 3 && nesting < 2) {
    const counter = COUNTERS[nesting]!
    const condition = less(v(counter), num(2 + rng.below(5)))
    const body = drawStatements(rng, 1 + rng.below(3), nesting + 1, [...counters, counter])
    return [set(counter, num(0)), { kind: 'while', condition, body: [...body, add(counter, num(1))] }]
  }
  const name = VARIABLES[rng.below(4)]!
  return [set(name, drawExpression(rng, 3, variables, true))]
}

function drawHelper(rng: Rng, name: string): FunctionNode {
  const parameters = ['x', 'y']
  const condition = drawExpression(rng, 2, parameters, false)
  const early: Statement = { kind: 'return', value: drawExpression(rng, 3, parameters, false) }
  const late: Statement = { kind: 'return', value: drawExpression(rng, 3, parameters, false) }
  return { name, parameters, body: [{ kind: 'if', condition, then: [early], otherwise: [] }, late] }
}

export function drawProgram(rng: Rng): FunctionNode[] {
  const helpers = HELPERS.map((name) => drawHelper(rng, name))
  const known = ['seed']
  const body: Statement[] = []
  for (const name of VARIABLES) {
    body.push(set(name, drawExpression(rng, 1, known, true)))
    known.push(name)
  }
  const loop = drawStatements(rng, 4 + rng.below(4), 0, ['n'])
  body.push(set('n', num(0)))
  body.push({ kind: 'while', condition: less(v('n'), num(LOOPS)), body: [...loop, add('n', num(1))] })
  const mixed = VARIABLES.map(v).reduce((left, right) => binary(XOR, left, right))
  body.push({ kind: 'return', value: binary(XOR, mixed, { kind: 'load', index: v('a') }) })
  return [{ name: 'main', parameters: known.slice(0, 1), body }, ...helpers]
}
