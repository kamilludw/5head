import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { compile } from './compiler.ts'
import {
  ADD, AND, CALL, DIV, ENTER, EQUAL, type FunctionNode, GET, JUMP, JUMP_IF_ZERO, LESS, LOAD, MUL, NOT, OR, PUSH, REM,
  RETURN, SET, SHL, SHR, STORE, SUB, XOR,
} from './language.ts'
import { FIB, PRIMES, drawProgram } from './programs.ts'

const GENERATED = 20
const MEMORY_WORDS = 1024
const STACK_WORDS = 4096
const FRAME_WORDS = 1024

type Outcome = { result: number; steps: number }

function execute(code: Int32Array, args: number[]): Outcome {
  const memory = new Int32Array(MEMORY_WORDS)
  const stack = new Int32Array(STACK_WORDS)
  /** Program counter and frame of every open call. */
  const frames = new Int32Array(FRAME_WORDS)
  stack.set(args)
  let top = args.length
  let frame = 0
  let depth = 0
  let pc = 0
  let steps = 0
  while (true) {
    steps++
    const opcode = code[pc++]!
    switch (opcode) {
      case PUSH:
        stack[top++] = code[pc++]!
        break
      case GET:
        stack[top++] = stack[frame + code[pc++]!]!
        break
      case SET:
        stack[frame + code[pc++]!] = stack[--top]!
        break
      case LOAD:
        stack[top - 1] = memory[stack[top - 1]! & (MEMORY_WORDS - 1)]!
        break
      case STORE:
        top -= 2
        memory[stack[top]! & (MEMORY_WORDS - 1)] = stack[top + 1]!
        break
      case ADD:
        top--
        stack[top - 1] = stack[top - 1]! + stack[top]!
        break
      case SUB:
        top--
        stack[top - 1] = stack[top - 1]! - stack[top]!
        break
      case MUL:
        top--
        stack[top - 1] = Math.imul(stack[top - 1]!, stack[top]!)
        break
      case DIV:
        top--
        // Infinity and NaN become 0.
        stack[top - 1] = stack[top - 1]! / stack[top]!
        break
      case REM:
        top--
        stack[top - 1] = stack[top - 1]! % stack[top]!
        break
      case AND:
        top--
        stack[top - 1] = stack[top - 1]! & stack[top]!
        break
      case OR:
        top--
        stack[top - 1] = stack[top - 1]! | stack[top]!
        break
      case XOR:
        top--
        stack[top - 1] = stack[top - 1]! ^ stack[top]!
        break
      case SHL:
        top--
        stack[top - 1] = stack[top - 1]! << stack[top]!
        break
      case SHR:
        top--
        stack[top - 1] = stack[top - 1]! >> stack[top]!
        break
      case LESS:
        top--
        stack[top - 1] = stack[top - 1]! < stack[top]! ? 1 : 0
        break
      case EQUAL:
        top--
        stack[top - 1] = stack[top - 1]! === stack[top]! ? 1 : 0
        break
      case NOT:
        stack[top - 1] = stack[top - 1]! === 0 ? 1 : 0
        break
      case JUMP:
        pc = code[pc]!
        break
      case JUMP_IF_ZERO:
        pc = stack[--top]! === 0 ? code[pc]! : pc + 1
        break
      case CALL:
        frames[depth++] = pc + 2
        frames[depth++] = frame
        frame = top - code[pc + 1]!
        pc = code[pc]!
        break
      case ENTER:
        for (let left = code[pc++]!; left > 0; left--) stack[top++] = 0
        break
      case RETURN: {
        const result = stack[top - 1]!
        if (depth === 0) return { result, steps }
        stack[frame] = result
        top = frame + 1
        frame = frames[--depth]!
        pc = frames[--depth]!
        break
      }
      default:
        throw new Error(`bad opcode ${opcode} at ${pc - 1}`)
    }
  }
}

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  const compileAndRun = (program: FunctionNode[], args: number[]) => {
    const code = compile(program)
    const { result, steps } = execute(code, args)
    for (const word of code) hash.add(word)
    for (const n of [code.length, result, steps]) hash.add(n)
  }
  compileAndRun(PRIMES, [1000 + rng.below(25), 50])
  compileAndRun(FIB, [20 + rng.below(3)])
  for (let n = 0; n < GENERATED; n++) {
    const program = drawProgram(rng)
    compileAndRun(program, [rng.below(1_000_000)])
  }
  return hash.value
})
