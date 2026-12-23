import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const RANDOM_FORMULAS = 8
const RANDOM_VARIABLES = 110
const RANDOM_CLAUSES = 468
const COLOURINGS = 10
const SCREENS = 120
const CREATIVES = 3
const PAIRS_IN_SIGHT = 276
const PIGEONS = 8
const HOLES = 7
const DECISION_LIMIT = 20_000

/** `2 * v` says that variable `v` is true, `2 * v + 1` that it is false. */
type Literal = number
type Clause = Literal[]
type Formula = { variables: number; clauses: Clause[] }

function isTrue(variable: number): Literal {
  return 2 * variable
}

function isFalse(variable: number): Literal {
  return 2 * variable + 1
}

function negate(literal: Literal): Literal {
  return literal ^ 1
}

function drawRandomFormula(rng: Rng): Formula {
  const clauses = Array.from({ length: RANDOM_CLAUSES }, () => {
    const clause: Clause = []
    while (clause.length < 3) {
      const variable = rng.below(RANDOM_VARIABLES)
      if (clause.some((literal) => literal >> 1 === variable)) continue
      clause.push(rng.below(2) === 0 ? isTrue(variable) : isFalse(variable))
    }
    return clause
  })
  return { variables: RANDOM_VARIABLES, clauses }
}

/** Screens in sight of each other must not show the same creative. */
function drawColouring(rng: Rng): Formula {
  const shows = (screen: number, creative: number) => CREATIVES * screen + creative
  const clauses: Clause[] = [[isTrue(shows(0, 0))]]
  for (let screen = 0; screen < SCREENS; screen++) {
    clauses.push(Array.from({ length: CREATIVES }, (_, creative) => isTrue(shows(screen, creative))))
  }
  for (let pair = 0; pair < PAIRS_IN_SIGHT; pair++) {
    const a = rng.below(SCREENS)
    const b = (a + 1 + rng.below(SCREENS - 1)) % SCREENS
    for (let creative = 0; creative < CREATIVES; creative++) {
      clauses.push([isFalse(shows(a, creative)), isFalse(shows(b, creative))])
    }
  }
  return { variables: SCREENS * CREATIVES, clauses }
}

/** One creative more than there are slots; no two may share one. */
function drawPigeonhole(rng: Rng): Formula {
  const variables = Array.from({ length: PIGEONS * HOLES }, (_, v) => v)
  for (let k = variables.length - 1; k > 0; k--) {
    const other = rng.below(k + 1)
    const variable = variables[k]!
    variables[k] = variables[other]!
    variables[other] = variable
  }
  const takes = (pigeon: number, hole: number) => variables[HOLES * pigeon + hole]!
  const clauses: Clause[] = []
  for (let pigeon = 0; pigeon < PIGEONS; pigeon++) {
    clauses.push(Array.from({ length: HOLES }, (_, hole) => isTrue(takes(pigeon, hole))))
  }
  for (let hole = 0; hole < HOLES; hole++) {
    for (let a = 0; a < PIGEONS; a++) {
      for (let b = a + 1; b < PIGEONS; b++) clauses.push([isFalse(takes(a, hole)), isFalse(takes(b, hole))])
    }
  }
  return { variables: variables.length, clauses }
}

const OUTCOMES = ['holds', 'cannotHold', 'gaveUp'] as const
type Outcome = (typeof OUTCOMES)[number]

/** What became of a clause when one of its watched literals turned false. */
type Visit = 'moved' | 'kept' | 'conflict'

const UNSET = 0
const TRUE = 1
const FALSE = -1

type Decision = {
  /** The length of the trail before it. */
  mark: number
  /** Whether the other value has failed already. */
  turned: boolean
}

class Solver {
  decisions = 0
  propagated = 0
  conflicts = 0
  /** Per literal: `UNSET`, `TRUE` or `FALSE`. */
  readonly values: Int8Array
  private readonly clauses: Clause[]
  /** Per literal, the clauses that have it in one of their first two places. */
  private readonly watches: number[][]
  /** The literals set, in order. */
  private readonly trail: Literal[] = []
  /** How much of the trail has been propagated. */
  private done = 0
  private readonly open: Decision[] = []
  /** The literal to try first for each variable, in the order in which they are decided. */
  private readonly preferences: Literal[]

  constructor({ variables, clauses }: Formula) {
    this.values = new Int8Array(2 * variables)
    this.clauses = clauses.map((clause) => clause.slice())
    this.watches = Array.from({ length: 2 * variables }, () => [])
    const points = new Array<number>(2 * variables).fill(0)
    for (const [c, clause] of clauses.entries()) {
      for (const literal of clause) points[literal]! += 64 >> clause.length
      if (clause.length < 2) continue
      this.watches[clause[0]!]!.push(c)
      this.watches[clause[1]!]!.push(c)
    }
    const weight = (v: number) => points[isTrue(v)]! + points[isFalse(v)]!
    this.preferences = Array.from({ length: variables }, (_, v) => v)
      .sort((a, b) => weight(b) - weight(a) || a - b)
      .map((v) => (points[isTrue(v)]! >= points[isFalse(v)]! ? isTrue(v) : isFalse(v)))
  }

  solve(): Outcome {
    for (const clause of this.clauses) {
      if (clause.length !== 1 || this.values[clause[0]!] === TRUE) continue
      if (this.values[clause[0]!] === FALSE) return 'cannotHold'
      this.set(clause[0]!)
    }
    while (true) {
      while (!this.propagate()) {
        this.conflicts++
        if (!this.turnLastDecision()) return 'cannotHold'
      }
      const next = this.preferences.find((literal) => this.values[literal] === UNSET)
      if (next === undefined) return 'holds'
      if (this.decisions === DECISION_LIMIT) return 'gaveUp'
      this.decisions++
      this.open.push({ mark: this.trail.length, turned: false })
      this.set(next)
    }
  }

  private set(literal: Literal): void {
    this.values[literal] = TRUE
    this.values[negate(literal)] = FALSE
    this.trail.push(literal)
  }

  /** Sets all that follows from the trail; false on a conflict. */
  private propagate(): boolean {
    while (this.done < this.trail.length) {
      const falseLiteral = negate(this.trail[this.done++]!)
      // Nothing joins this list on the way: a clause only moves to a literal that is not false.
      const watchers = this.watches[falseLiteral]!
      let kept = 0
      let conflict = false
      for (const c of watchers) {
        const visit: Visit = conflict ? 'kept' : this.visit(c, falseLiteral)
        if (visit === 'moved') continue
        conflict ||= visit === 'conflict'
        watchers[kept++] = c
      }
      watchers.length = kept
      if (conflict) return false
    }
    return true
  }

  private visit(c: number, falseLiteral: Literal): Visit {
    const clause = this.clauses[c]!
    if (clause[0] === falseLiteral) {
      clause[0] = clause[1]!
      clause[1] = falseLiteral
    }
    const first = clause[0]!
    if (this.values[first] === TRUE) return 'kept'
    for (let k = 2; k < clause.length; k++) {
      const literal = clause[k]!
      if (this.values[literal] === FALSE) continue
      clause[1] = literal
      clause[k] = falseLiteral
      this.watches[literal]!.push(c)
      return 'moved'
    }
    if (this.values[first] === FALSE) return 'conflict'
    this.propagated++
    this.set(first)
    return 'kept'
  }

  /** Goes back to the last decision with a value left to try, and tries it; false if there is none. */
  private turnLastDecision(): boolean {
    while (true) {
      const decision = this.open.pop()
      if (decision === undefined) return false
      const { mark, turned } = decision
      const decided = this.trail[mark]!
      for (const literal of this.trail.splice(mark)) {
        this.values[literal] = UNSET
        this.values[negate(literal)] = UNSET
      }
      this.done = mark
      if (turned) continue
      this.open.push({ mark, turned: true })
      this.set(negate(decided))
      return true
    }
  }
}

function hashSolution(hash: Hash, formula: Formula): void {
  const solver = new Solver(formula)
  const outcome = solver.solve()
  hash.add(OUTCOMES.indexOf(outcome))
  for (const count of [solver.decisions, solver.propagated, solver.conflicts]) hash.add(count)
  if (outcome !== 'holds') return
  const satisfied = formula.clauses.filter((clause) => clause.some((literal) => solver.values[literal] === TRUE))
  hash.add(satisfied.length)
  for (let v = 0; v < formula.variables; v++) hash.add(solver.values[isTrue(v)] === TRUE ? 1 : 0)
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < RANDOM_FORMULAS; n++) hashSolution(hash, drawRandomFormula(rng))
  for (let n = 0; n < COLOURINGS; n++) hashSolution(hash, drawColouring(rng))
  hashSolution(hash, drawPigeonhole(rng))
  return hash.value
})
