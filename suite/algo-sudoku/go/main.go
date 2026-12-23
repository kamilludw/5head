package main

import (
	"math/bits"

	lib "fivehead/lib/go"
)

const (
	puzzleCount = 300
	solves      = 1500
	cellCount   = 81
	allDigits   = 0b111111111
)

// grid has a digit for each cell, row by row; 0 is open.
type grid [cellCount]uint8

var (
	// unitsOf has the row, the column and the box of each cell, as units: rows 0-8, columns 9-17, boxes 18-26.
	unitsOf [cellCount][3]int
	// cellsOf has the cells of each unit, ascending.
	cellsOf [27][]int
)

func init() {
	for cell := range unitsOf {
		row, column := cell/9, cell%9
		unitsOf[cell] = [3]int{row, 9 + column, 18 + row/3*3 + column/3}
		for _, unit := range unitsOf[cell] {
			cellsOf[unit] = append(cellsOf[unit], cell)
		}
	}
}

func hasOneBit(mask uint16) bool { return mask != 0 && mask&(mask-1) == 0 }

type board struct {
	digits grid
	used   [27]uint16 // for each unit the digits it has; bit d-1 is digit d
	open   int
}

func newBoard(digits *grid) *board {
	b := &board{open: cellCount}
	for cell, digit := range digits {
		if digit != 0 {
			b.place(cell, 1<<(digit-1))
		}
	}
	return b
}

// place takes the digit as a mask.
func (b *board) place(cell int, bit uint16) {
	b.digits[cell] = uint8(bits.Len16(bit))
	for _, unit := range unitsOf[cell] {
		b.used[unit] |= bit
	}
	b.open--
}

// candidates returns the digits that may go in an open cell.
func (b *board) candidates(cell int) uint16 {
	units := &unitsOf[cell]
	return allDigits &^ (b.used[units[0]] | b.used[units[1]] | b.used[units[2]])
}

// propagate places what follows from the rules; false if that leads nowhere.
func (b *board) propagate() bool {
	for {
		before := b.open
		if !b.placeNakedSingles() || !b.placeHiddenSingles() {
			return false
		}
		if b.open == before {
			return true
		}
	}
}

func (b *board) placeNakedSingles() bool {
	for cell := range cellCount {
		if b.digits[cell] != 0 {
			continue
		}
		mask := b.candidates(cell)
		if mask == 0 {
			return false
		}
		if hasOneBit(mask) {
			b.place(cell, mask)
		}
	}
	return true
}

func (b *board) placeHiddenSingles() bool {
	for unit, cells := range cellsOf {
		var once, twice uint16
		for _, cell := range cells {
			if b.digits[cell] != 0 {
				continue
			}
			mask := b.candidates(cell)
			twice |= once & mask
			once |= mask
		}
		if once|b.used[unit] != allDigits {
			return false
		}
		hidden := once &^ twice
		if hidden == 0 {
			continue
		}
		for _, cell := range cells {
			if b.digits[cell] != 0 {
				continue
			}
			mask := b.candidates(cell) & hidden
			if mask == 0 {
				continue
			}
			if !hasOneBit(mask) {
				return false
			}
			b.place(cell, mask)
		}
	}
	return true
}

// tightestCell returns the open cell with the fewest candidates, the first of equals.
func (b *board) tightestCell() int {
	best, fewest := 0, 10
	for cell := range cellCount {
		if b.digits[cell] != 0 {
			continue
		}
		if count := bits.OnesCount16(b.candidates(cell)); count < fewest {
			best, fewest = cell, count
		}
	}
	return best
}

// search looks for solutions until it has limit of them.
type search struct {
	limit     int
	guesses   int
	solutions []grid
}

func newSearch(puzzle *grid, limit int) *search {
	s := &search{limit: limit}
	s.visit(newBoard(puzzle))
	return s
}

func (s *search) visit(b *board) {
	if !b.propagate() {
		return
	}
	if b.open == 0 {
		s.solutions = append(s.solutions, b.digits)
		return
	}
	cell := b.tightestCell()
	for rest := b.candidates(cell); rest != 0; rest &= rest - 1 {
		s.guesses++
		next := *b
		next.place(cell, rest&-rest)
		s.visit(&next)
		if len(s.solutions) == s.limit {
			return
		}
	}
}

func shuffle(rng *lib.Rng, items []int) []int {
	for i := len(items) - 1; i > 0; i-- {
		j := rng.Below(i + 1)
		items[i], items[j] = items[j], items[i]
	}
	return items
}

func makePuzzle(rng *lib.Rng) grid {
	var seeds grid
	for _, unit := range []int{18, 22, 26} {
		digits := shuffle(rng, []int{1, 2, 3, 4, 5, 6, 7, 8, 9})
		for n, cell := range cellsOf[unit] {
			seeds[cell] = uint8(digits[n])
		}
	}
	puzzle := newSearch(&seeds, 1).solutions[0]
	cells := make([]int, cellCount)
	for cell := range cells {
		cells[cell] = cell
	}
	for _, cell := range shuffle(rng, cells) {
		digit := puzzle[cell]
		puzzle[cell] = 0
		if len(newSearch(&puzzle, 2).solutions) == 2 {
			puzzle[cell] = digit
		}
	}
	return puzzle
}

// drawOrder returns an order of the rows, or columns, that keeps those of a box together.
func drawOrder(rng *lib.Rng) []int {
	var order []int
	for _, band := range shuffle(rng, []int{0, 1, 2}) {
		for _, line := range shuffle(rng, []int{0, 1, 2}) {
			order = append(order, band*3+line)
		}
	}
	return order
}

// disguise returns the same puzzle to a mathematician, another one to the solver.
func disguise(rng *lib.Rng, puzzle *grid) *grid {
	isTransposed := rng.Below(2) == 1
	rows := drawOrder(rng)
	columns := drawOrder(rng)
	digits := shuffle(rng, []int{1, 2, 3, 4, 5, 6, 7, 8, 9})
	var disguised grid
	for cell := range disguised {
		row, column := rows[cell/9], columns[cell%9]
		if isTransposed {
			row, column = column, row
		}
		if digit := puzzle[row*9+column]; digit != 0 {
			disguised[cell] = uint8(digits[digit-1])
		}
	}
	return &disguised
}

func main() {
	setupRng := lib.NewRng(1)
	puzzles := make([]grid, puzzleCount)
	for n := range puzzles {
		puzzles[n] = makePuzzle(setupRng)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range solves {
			puzzle := &puzzles[rng.Below(puzzleCount)]
			s := newSearch(disguise(rng, puzzle), 2)
			hash.AddInt(s.guesses)
			hash.AddInt(len(s.solutions))
			for _, digit := range s.solutions[0] {
				hash.Add(uint32(digit))
			}
		}
		return hash.Value()
	})
}
