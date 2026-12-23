import { type Program, parse } from 'acorn'
import { full, simple } from 'acorn-walk'
import { generate } from 'astring'
import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makeModule } from './modules.ts'
import { shortenLocals } from './rename.ts'

const MODULES = 120
const BATCH = 10

function countUp(counts: Map<string, number>, key: string): void {
  counts.set(key, (counts.get(key) ?? 0) + 1)
}

/** How many nodes there are of each type, and how often each function is called by its name. */
function count(program: Program, nodes: Map<string, number>, calls: Map<string, number>): void {
  full(program, (node) => countUp(nodes, node.type))
  simple(program, {
    CallExpression({ callee }) {
      if (callee.type === 'Identifier') countUp(calls, callee.name)
      else if (callee.type === 'MemberExpression' && callee.property.type === 'Identifier') countUp(calls, `.${callee.property.name}`)
    },
  })
}

function hashCounts(hash: Hash, counts: Map<string, number>): void {
  for (const key of [...counts.keys()].sort()) {
    hash.addString(key)
    hash.add(counts.get(key)!)
  }
}

const encoder = new TextEncoder()
const setup = new Rng(1)
const modules = Array.from({ length: MODULES }, () => makeModule(setup))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  const nodes = new Map<string, number>()
  const calls = new Map<string, number>()
  for (let n = 0; n < BATCH; n++) {
    const program = parse(modules[rng.below(MODULES)]!, { ecmaVersion: 2025, sourceType: 'module' })
    count(program, nodes, calls)
    hash.add(shortenLocals(program))
    const bytes = encoder.encode(generate(program))
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  hashCounts(hash, nodes)
  hashCounts(hash, calls)
  return hash.value
})
