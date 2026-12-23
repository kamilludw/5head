import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const PUZZLES = 300
const SOLVES = 1500
const CELLS = 81
const ALL_DIGITS = 0b111111111

/** A digit for each cell, row by row; 0 is open. */
type Digits = Uint8Array

/** The row, the column and the box of each cell, as units: rows 0-8, columns 9-17, boxes 18-26. */
const UNITS_OF = Array.from({ length: CELLS }, (_, cell) => {
  const row = Math.floor(cell / 9)
  const column = cell % 9
  return [row, 9 + column, 18 + Math.floor(row / 3) * 3 + Math.floor(column / 3)]
})
/** The cells of each unit, ascending. */
const CELLS_OF = Array.from({ length: 27 }, (_, unit) =>
  Array.from({ length: CELLS }, (_, cell) => cell).filter((cell) => UNITS_OF[cell]!.includes(unit)),
)

function hasOneBit(mask: number): boolean {
  return mask !== 0 && (mask & (mask - 1)) === 0
}

function countBits(mask: number): number {
  let count = 0
  for (let rest = mask; rest !== 0; rest &= rest - 1) count++
  return count
}

class Board {
  readonly digits: Digits
  open: number
  /** For each unit the digits it has; bit d - 1 is digit d. */
  private readonly used: Uint16Array

  private constructor(digits: Digits, used: Uint16Array, open: number) {
    this.digits = digits
    this.used = used
    this.open = open
  }

  static from(digits: Digits): Board {
    const board = new Board(new Uint8Array(CELLS), new Uint16Array(27), CELLS)
    for (const [cell, digit] of digits.entries()) if (digit !== 0) board.place(cell, 1 << (digit - 1))
    return board
  }

  copy(): Board {
    return new Board(this.digits.slice(), this.used.slice(), this.open)
  }

  /** `bit` is the digit as a mask. */
  place(cell: number, bit: number): void {
    this.digits[cell] = 32 - Math.clz32(bit)
    for (const unit of UNITS_OF[cell]!) this.used[unit]! |= bit
    this.open--
  }

  /** The digits that may go in an open cell. */
  candidates(cell: number): number {
    const [row, column, box] = UNITS_OF[cell]!
    return ALL_DIGITS & ~(this.used[row!]! | this.used[column!]! | this.used[box!]!)
  }

  /** Places what follows from the rules; false if that leads nowhere. */
  propagate(): boolean {
    let before: number
    do {
      before = this.open
      if (!this.placeNakedSingles() || !this.placeHiddenSingles()) return false
    } while (this.open < before)
    return true
  }

  private placeNakedSingles(): boolean {
    for (let cell = 0; cell < CELLS; cell++) {
      if (this.digits[cell] !== 0) continue
      const mask = this.candidates(cell)
      if (mask === 0) return false
      if (hasOneBit(mask)) this.place(cell, mask)
    }
    return true
  }

  private placeHiddenSingles(): boolean {
    for (const [unit, cells] of CELLS_OF.entries()) {
      let once = 0
      let twice = 0
      for (const cell of cells) {
        if (this.digits[cell] !== 0) continue
        const mask = this.candidates(cell)
        twice |= once & mask
        once |= mask
      }
      if ((once | this.used[unit]!) !== ALL_DIGITS) return false
      const hidden = once & ~twice
      if (hidden === 0) continue
      for (const cell of cells) {
        if (this.digits[cell] !== 0) continue
        const mask = this.candidates(cell) & hidden
        if (mask === 0) continue
        if (!hasOneBit(mask)) return false
        this.place(cell, mask)
      }
    }
    return true
  }

  /** The open cell with the fewest candidates; the first of equals. */
  tightestCell(): number {
    let best = 0
    let fewest = 10
    for (let cell = 0; cell < CELLS; cell++) {
      if (this.digits[cell] !== 0) continue
      const count = countBits(this.candidates(cell))
      if (count < fewest) {
        best = cell
        fewest = count
      }
    }
    return best
  }
}

/** Looks for solutions until it has `limit` of them. */
class Search {
  guesses = 0
  readonly solutions: Digits[] = []
  private readonly limit: number

  constructor(puzzle: Digits, limit: number) {
    this.limit = limit
    this.visit(Board.from(puzzle))
  }

  private visit(board: Board): void {
    if (!board.propagate()) return
    if (board.open === 0) {
      this.solutions.push(board.digits)
      return
    }
    const cell = board.tightestCell()
    for (let rest = board.candidates(cell); rest !== 0; rest &= rest - 1) {
      this.guesses++
      const next = board.copy()
      next.place(cell, rest & -rest)
      this.visit(next)
      if (this.solutions.length === this.limit) return
    }
  }
}

function shuffled(rng: Rng, items: number[]): number[] {
  for (let i = items.length - 1; i > 0; i--) {
    const j = rng.below(i + 1)
    const item = items[i]!
    items[i] = items[j]!
    items[j] = item
  }
  return items
}

function makePuzzle(rng: Rng): Digits {
  const seeds = new Uint8Array(CELLS)
  for (const unit of [18, 22, 26]) {
    const digits = shuffled(rng, [1, 2, 3, 4, 5, 6, 7, 8, 9])
    for (const [n, cell] of CELLS_OF[unit]!.entries()) seeds[cell] = digits[n]!
  }
  const puzzle = new Search(seeds, 1).solutions[0]!.slice()
  const cells = Array.from({ length: CELLS }, (_, cell) => cell)
  for (const cell of shuffled(rng, cells)) {
    const digit = puzzle[cell]!
    puzzle[cell] = 0
    if (new Search(puzzle, 2).solutions.length === 2) puzzle[cell] = digit
  }
  return puzzle
}

/** An order of the rows, or columns, that keeps those of a box together. */
function drawOrder(rng: Rng): number[] {
  return shuffled(rng, [0, 1, 2]).flatMap((band) => shuffled(rng, [0, 1, 2]).map((line) => band * 3 + line))
}

/** The same puzzle to a mathematician, another one to the solver. */
function disguise(rng: Rng, puzzle: Digits): Digits {
  const isTransposed = rng.below(2) === 1
  const rows = drawOrder(rng)
  const columns = drawOrder(rng)
  const digits = shuffled(rng, [1, 2, 3, 4, 5, 6, 7, 8, 9])
  return puzzle.map((_, cell) => {
    const row = rows[Math.floor(cell / 9)]!
    const column = columns[cell % 9]!
    const digit = puzzle[isTransposed ? column * 9 + row : row * 9 + column]!
    return digit === 0 ? 0 : digits[digit - 1]!
  })
}

const setupRng = new Rng(1)
const puzzles = Array.from({ length: PUZZLES }, () => makePuzzle(setupRng))

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < SOLVES; n++) {
    const puzzle = puzzles[rng.below(PUZZLES)]!
    const { guesses, solutions } = new Search(disguise(rng, puzzle), 2)
    hash.add(guesses)
    hash.add(solutions.length)
    for (const digit of solutions[0]!) hash.add(digit)
  }
  return hash.value
})
