import {
  CALL, ENTER, type Expression, type FunctionNode, GET, JUMP, JUMP_IF_ZERO, LOAD, NOT, PUSH, RETURN, SET, STORE,
  type Statement,
} from './language.ts'

class Compiler {
  private readonly code: number[] = []
  private readonly addresses = new Map<string, number>()
  /** Operands that wait for the address of a function. */
  private readonly calls: { at: number; target: string }[] = []
  private slots = new Map<string, number>()

  compile(program: FunctionNode[]): Int32Array {
    for (const node of program) this.addFunction(node)
    for (const { at, target } of this.calls) {
      const address = this.addresses.get(target)
      if (address === undefined) throw new Error(`no function ${target}`)
      this.code[at] = address
    }
    return Int32Array.from(this.code)
  }

  private addFunction({ name, parameters, body }: FunctionNode): void {
    this.addresses.set(name, this.code.length)
    this.slots = new Map(parameters.map((parameter, slot) => [parameter, slot]))
    this.code.push(ENTER, 0)
    const variableCount = this.code.length - 1
    this.addStatements(body)
    this.code.push(PUSH, 0, RETURN)
    this.code[variableCount] = this.slots.size - parameters.length
  }

  private addStatements(statements: Statement[]): void {
    for (const statement of statements) this.addStatement(statement)
  }

  private addStatement(node: Statement): void {
    switch (node.kind) {
      case 'set': {
        this.addExpression(node.value)
        const slot = this.slots.get(node.name) ?? this.slots.size
        this.slots.set(node.name, slot)
        this.code.push(SET, slot)
        break
      }
      case 'store':
        this.addExpression(node.index)
        this.addExpression(node.value)
        this.code.push(STORE)
        break
      case 'if': {
        this.addExpression(node.condition)
        const toOtherwise = this.addJump(JUMP_IF_ZERO)
        this.addStatements(node.then)
        if (node.otherwise.length === 0) {
          this.land(toOtherwise)
          break
        }
        const toEnd = this.addJump(JUMP)
        this.land(toOtherwise)
        this.addStatements(node.otherwise)
        this.land(toEnd)
        break
      }
      case 'while': {
        const start = this.code.length
        this.addExpression(node.condition)
        const toEnd = this.addJump(JUMP_IF_ZERO)
        this.addStatements(node.body)
        this.code.push(JUMP, start)
        this.land(toEnd)
        break
      }
      case 'return':
        this.addExpression(node.value)
        this.code.push(RETURN)
        break
    }
  }

  private addExpression(node: Expression): void {
    switch (node.kind) {
      case 'number':
        this.code.push(PUSH, node.value)
        break
      case 'variable': {
        const slot = this.slots.get(node.name)
        if (slot === undefined) throw new Error(`no variable ${node.name}`)
        this.code.push(GET, slot)
        break
      }
      case 'load':
        this.addExpression(node.index)
        this.code.push(LOAD)
        break
      case 'not':
        this.addExpression(node.operand)
        this.code.push(NOT)
        break
      case 'call':
        for (const arg of node.args) this.addExpression(arg)
        this.calls.push({ at: this.code.length + 1, target: node.target })
        this.code.push(CALL, 0, node.args.length)
        break
      case 'binary':
        this.addExpression(node.left)
        this.addExpression(node.right)
        this.code.push(node.operation)
        break
    }
  }

  /** Returns where the address belongs; `land` fills it in. */
  private addJump(opcode: number): number {
    this.code.push(opcode, 0)
    return this.code.length - 1
  }

  private land(at: number): void {
    this.code[at] = this.code.length
  }
}

export function compile(program: FunctionNode[]): Int32Array {
  return new Compiler().compile(program)
}
