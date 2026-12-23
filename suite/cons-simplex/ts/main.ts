import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const PROGRAMMES = 36
const CAMPAIGNS = 10
const SCREENS = 24
/** The first screens are at stations. */
const STATIONS = 8
const PIVOT_LIMIT = 5_000
/** What is nearer to 0 than this counts as 0. */
const EPSILON = 1e-9
const INFEASIBLE_ABOVE = 1e-7

type Relation = 'atMost' | 'atLeast' | 'equal'
/** A sum of variables times coefficients, compared with a limit of at least 0. */
type Constraint = { coefficients: Float64Array; relation: Relation; limit: number }
/** Maximise the objective over variables of at least 0. */
type Programme = { objective: Float64Array; constraints: Constraint[] }

type Pair = { campaign: number; screen: number; attention: number; price: number }
type Campaign = { goal: number; stationShare: number; budgetFactor: number }

function drawProgramme(rng: Rng): Programme {
  const capacities = Array.from({ length: SCREENS }, () => 20 + 60 * rng.float())
  const campaigns: Campaign[] = []
  const pairs: Pair[] = []
  for (let campaign = 0; campaign < CAMPAIGNS; campaign++) {
    const goal = 30 + 90 * rng.float()
    const stationShare = 0.1 + 0.3 * rng.float()
    const budgetFactor = 0.8 + 0.3 * rng.float()
    campaigns.push({ goal, stationShare, budgetFactor })
    for (let screen = 0; screen < SCREENS; screen++) {
      if (rng.below(100) >= 45) continue
      const attention = 1 + 9 * rng.float()
      pairs.push({ campaign, screen, attention, price: 2 + 8 * rng.float() })
    }
  }

  const sumOver = (coefficient: (pair: Pair) => number) => Float64Array.from(pairs, coefficient)
  const constraints: Constraint[] = capacities.map((limit, s) => {
    return { coefficients: sumOver(({ screen }) => (screen === s ? 1 : 0)), relation: 'atMost', limit }
  })
  for (const [c, { goal, stationShare, budgetFactor }] of campaigns.entries()) {
    const own = pairs.filter(({ campaign }) => campaign === c)
    const priceSum = own.reduce((sum, { price }) => sum + price, 0)
    const budget = (budgetFactor * goal * priceSum) / Math.max(1, own.length)
    constraints.push(
      { coefficients: sumOver(({ campaign }) => (campaign === c ? 1 : 0)), relation: 'equal', limit: goal },
      {
        coefficients: sumOver(({ campaign, screen }) => (campaign === c && screen < STATIONS ? 1 : 0)),
        relation: 'atLeast',
        limit: stationShare * goal,
      },
      { coefficients: sumOver(({ campaign, price }) => (campaign === c ? price : 0)), relation: 'atMost', limit: budget },
    )
  }
  return { objective: sumOver(({ attention }) => attention), constraints }
}

const OUTCOMES = ['optimal', 'infeasible', 'unbounded', 'gaveUp'] as const
type Outcome = (typeof OUTCOMES)[number]

/** Column 0 holds the limits, then come the variables, the slacks and the artificials. */
class Tableau {
  pivots = 0
  /** What the objective gains per unit of each column; column 0 is minus its value. */
  gains = new Float64Array()
  private rows: Float64Array[]
  /** The column of the basic variable of each row. */
  private readonly basis: number[] = []
  private readonly objective: Float64Array
  private readonly firstArtificial: number
  private readonly width: number

  constructor({ objective, constraints }: Programme) {
    const slacks = constraints.filter(({ relation }) => relation !== 'equal').length
    const artificials = constraints.filter(({ relation }) => relation !== 'atMost').length
    this.objective = objective
    this.firstArtificial = 1 + objective.length + slacks
    this.width = this.firstArtificial + artificials
    let slack = 1 + objective.length
    let artificial = this.firstArtificial
    this.rows = constraints.map(({ coefficients, relation, limit }) => {
      const row = new Float64Array(this.width)
      row[0] = limit
      row.set(coefficients, 1)
      if (relation === 'atMost') this.basis.push(slack)
      else {
        this.basis.push(artificial)
        row[artificial++] = 1
      }
      if (relation !== 'equal') row[slack++] = relation === 'atMost' ? 1 : -1
      return row
    })
  }

  solve(): Outcome {
    const shortfall = new Float64Array(this.width).fill(-1, this.firstArtificial)
    const feasible = this.maximise(shortfall)
    if (feasible !== 'optimal') return feasible
    if (this.gains[0]! > INFEASIBLE_ABOVE) return 'infeasible'
    this.dropArtificials()
    const costs = new Float64Array(this.width)
    costs.set(this.objective, 1)
    return this.maximise(costs)
  }

  /** The value of each variable of the programme. */
  solution(): Float64Array {
    const values = new Float64Array(this.objective.length)
    for (const [r, column] of this.basis.entries()) {
      if (column <= values.length) values[column - 1] = this.rows[r]![0]!
    }
    return values
  }

  private maximise(costs: Float64Array): Outcome {
    this.gains = costs.slice(0, this.rows[0]!.length)
    for (const [r, row] of this.rows.entries()) subtractMultiple(this.gains, costs[this.basis[r]!]!, row)
    while (true) {
      const entering = this.gains.findIndex((gain, column) => column > 0 && gain > EPSILON)
      if (entering < 0) return 'optimal'
      const leaving = this.leavingRow(entering)
      if (leaving === undefined) return 'unbounded'
      if (this.pivots === PIVOT_LIMIT) return 'gaveUp'
      this.pivot(leaving, entering)
    }
  }

  private leavingRow(entering: number): number | undefined {
    let leaving: number | undefined
    let smallest = Infinity
    for (const [r, row] of this.rows.entries()) {
      if (row[entering]! <= EPSILON) continue
      const ratio = row[0]! / row[entering]!
      if (ratio < smallest || (ratio === smallest && this.basis[r]! < this.basis[leaving!]!)) {
        leaving = r
        smallest = ratio
      }
    }
    return leaving
  }

  private pivot(r: number, column: number): void {
    const pivotRow = this.rows[r]!
    const element = pivotRow[column]!
    for (let j = 0; j < pivotRow.length; j++) pivotRow[j]! /= element
    for (const row of this.rows) if (row !== pivotRow) subtractMultiple(row, row[column]!, pivotRow)
    subtractMultiple(this.gains, this.gains[column]!, pivotRow)
    this.basis[r] = column
    this.pivots++
  }

  private dropArtificials(): void {
    for (const [r, row] of this.rows.entries()) {
      if (this.basis[r]! < this.firstArtificial) continue
      const real = row.subarray(0, this.firstArtificial)
      const column = real.findIndex((element, j) => j > 0 && Math.abs(element) > EPSILON)
      if (column > 0) this.pivot(r, column)
    }
    this.rows = this.rows.map((row) => row.subarray(0, this.firstArtificial))
  }
}

function subtractMultiple(row: Float64Array, factor: number, other: Float64Array): void {
  if (factor === 0) return
  for (let j = 0; j < row.length; j++) row[j]! -= factor * other[j]!
}

function hashResult(hash: Hash, programme: Programme): void {
  const tableau = new Tableau(programme)
  const outcome = tableau.solve()
  const addRounded = (x: number) => hash.add(Math.floor(x * 1e6 + 0.5))
  hash.add(OUTCOMES.indexOf(outcome))
  hash.add(tableau.pivots)
  if (outcome === 'infeasible') addRounded(tableau.gains[0]!)
  if (outcome !== 'optimal') return
  const variables = programme.objective.length
  addRounded(-tableau.gains[0]!)
  for (const value of tableau.solution()) addRounded(value)
  // The rows of the screens come first, so their slacks do too.
  for (let screen = 0; screen < SCREENS; screen++) addRounded(-tableau.gains[1 + variables + screen]!)
}

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  for (let n = 0; n < PROGRAMMES; n++) hashResult(hash, drawProgramme(rng))
  return hash.value
})
