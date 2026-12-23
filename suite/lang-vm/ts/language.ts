export const PUSH = 0
export const GET = 1
export const SET = 2
export const LOAD = 3
export const STORE = 4
export const ADD = 5
export const SUB = 6
export const MUL = 7
export const DIV = 8
export const REM = 9
export const AND = 10
export const OR = 11
export const XOR = 12
export const SHL = 13
export const SHR = 14
export const LESS = 15
export const EQUAL = 16
export const NOT = 17
export const JUMP = 18
export const JUMP_IF_ZERO = 19
export const CALL = 20
export const ENTER = 21
export const RETURN = 22

export type Expression =
  | { kind: 'number'; value: number }
  | { kind: 'variable'; name: string }
  | { kind: 'load'; index: Expression }
  | { kind: 'not'; operand: Expression }
  | { kind: 'call'; target: string; args: Expression[] }
  /** `operation` is the opcode, ADD to EQUAL. */
  | { kind: 'binary'; operation: number; left: Expression; right: Expression }

export type Statement =
  | { kind: 'set'; name: string; value: Expression }
  | { kind: 'store'; index: Expression; value: Expression }
  | { kind: 'if'; condition: Expression; then: Statement[]; otherwise: Statement[] }
  | { kind: 'while'; condition: Expression; body: Statement[] }
  | { kind: 'return'; value: Expression }

export type FunctionNode = { name: string; parameters: string[]; body: Statement[] }

export function num(value: number): Expression {
  return { kind: 'number', value }
}

export function variable(name: string): Expression {
  return { kind: 'variable', name }
}

export function binary(operation: number, left: Expression, right: Expression): Expression {
  return { kind: 'binary', operation, left, right }
}

export function set(name: string, value: Expression): Statement {
  return { kind: 'set', name, value }
}
