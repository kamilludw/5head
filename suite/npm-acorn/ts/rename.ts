import type { AnyNode, Identifier, ObjectExpression, ObjectPattern, Pattern, Program } from 'acorn'
import { fullAncestor } from 'acorn-walk'

/** What a name stands for in its scope. Only names inside a statement of the module get a short one. */
type Binding = { statement: AnyNode | undefined; short?: string }
type Reference = { identifier: Identifier; binding: Binding }

const SCOPES = new Set<AnyNode['type']>(['Program', 'FunctionDeclaration', 'FunctionExpression', 'ArrowFunctionExpression', 'BlockStatement', 'ForStatement', 'ForInStatement', 'ForOfStatement', 'SwitchStatement', 'CatchClause'])
const RESERVED = new Set(['as', 'do', 'if', 'in', 'is', 'of', 'for', 'get', 'let', 'new', 'set', 'try', 'var'])

function namesIn(pattern: Pattern): string[] {
  switch (pattern.type) {
    case 'Identifier':
      return [pattern.name]
    case 'ObjectPattern':
      return pattern.properties.flatMap((property) => namesIn(property.type === 'RestElement' ? property.argument : property.value))
    case 'ArrayPattern':
      return pattern.elements.flatMap((element) => (element === null ? [] : namesIn(element)))
    case 'RestElement':
      return namesIn(pattern.argument)
    case 'AssignmentPattern':
      return namesIn(pattern.left)
    case 'MemberExpression':
      return []
  }
}

/** a, b, ... z, aa, ab, ... */
function shortName(n: number): string {
  const last = String.fromCharCode(97 + (n % 26))
  return n < 26 ? last : shortName(Math.floor(n / 26) - 1) + last
}

/** Every scope of a module with the names declared in it. `var` is not supported. */
class Scopes {
  private readonly bindings = new Map<AnyNode, Map<string, Binding>>()

  constructor(program: Program) {
    fullAncestor(program, (node, _state, ancestors) => {
      const outside = () => ancestors.slice(0, -1)
      switch (node.type) {
        case 'VariableDeclaration':
          return this.declare(node.declarations.flatMap(({ id }) => namesIn(id)), outside())
        case 'ImportDeclaration':
          return this.declare(node.specifiers.map(({ local }) => local.name), outside())
        case 'ClassDeclaration':
          return this.declare(node.id === null ? [] : [node.id.name], outside())
        case 'CatchClause':
          return this.declare(node.param ? namesIn(node.param) : [], ancestors)
        case 'FunctionDeclaration':
          this.declare(node.id === null ? [] : [node.id.name], outside())
          return this.declare(node.params.flatMap(namesIn), ancestors)
        case 'FunctionExpression':
        case 'ArrowFunctionExpression':
          return this.declare(node.params.flatMap(namesIn), ancestors)
      }
    })
  }

  /** Declares names in the innermost scope of `path`, which leads there from the program. */
  private declare(names: string[], path: AnyNode[]): void {
    const scope = path.findLast((node) => SCOPES.has(node.type))!
    let known = this.bindings.get(scope)
    if (known === undefined) {
      known = new Map()
      this.bindings.set(scope, known)
    }
    for (const name of names) known.set(name, { statement: scope.type === 'Program' ? undefined : path[1] })
  }

  find(name: string, path: AnyNode[]): Binding | undefined {
    for (let n = path.length - 1; n >= 0; n--) {
      const binding = this.bindings.get(path[n]!)?.get(name)
      if (binding !== undefined) return binding
    }
    return undefined
  }
}

/** Once its value has a new name, `{ total }` has to be written `{ total: a }`. */
function expandShorthands({ properties }: ObjectExpression | ObjectPattern): void {
  for (const property of properties) {
    if (property.type !== 'Property' || !property.shorthand || property.key.type !== 'Identifier') continue
    const target = property.value.type === 'AssignmentPattern' ? property.value.left : property.value
    property.shorthand = target.type === 'Identifier' && target.name === property.key.name
  }
}

/** Gives parameters and local variables short names, as a minifier does, and returns how many there were. */
export function shortenLocals(program: Program): number {
  const scopes = new Scopes(program)
  const references: Reference[] = []
  const objects: (ObjectExpression | ObjectPattern)[] = []
  const taken = new Set(RESERVED)
  fullAncestor(program, (node, _state, ancestors) => {
    if (node.type === 'ObjectExpression' || node.type === 'ObjectPattern') objects.push(node)
    if (node.type !== 'Identifier') return
    const parent = ancestors.at(-2)
    // A function's name belongs to the scope around it, not to the one of its parameters.
    const isFunctionName = parent?.type === 'FunctionDeclaration' && parent.id === node
    const binding = scopes.find(node.name, isFunctionName ? ancestors.slice(0, -2) : ancestors)
    if (binding?.statement === undefined) taken.add(node.name)
    else references.push({ identifier: node, binding })
  })

  // Within one statement of the module no short name is used twice, so none can hide another.
  const used = new Map<AnyNode, number>()
  let renamed = 0
  for (const { identifier, binding } of references) {
    if (binding.short === undefined) {
      const statement = binding.statement!
      let n = used.get(statement) ?? 0
      while (taken.has(shortName(n))) n++
      binding.short = shortName(n)
      used.set(statement, n + 1)
      renamed++
    }
    identifier.name = binding.short
  }
  for (const object of objects) expandShorthands(object)
  return renamed
}
