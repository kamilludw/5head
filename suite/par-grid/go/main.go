package main

import (
	"sync"

	lib "fivehead/lib/go"
)

const (
	width        = 1_280
	height       = 1_024
	steps        = 40
	threads      = 4
	plateCount   = 64
	largestPlate = 80
	ambient      = 20
	sampleEvery  = 101
)

// plate is a rectangle that starts out hotter than the rest.
type plate struct {
	left, top, width, height int
	temperature              float64
}

func drawPlate(rng *lib.Rng) plate {
	return plate{
		left:        rng.Below(width - largestPlate),
		top:         rng.Below(height - largestPlate),
		width:       20 + rng.Below(60),
		height:      20 + rng.Below(60),
		temperature: 40 + float64(50*rng.Float()),
	}
}

// inBands runs work on 4 goroutines, each with a quarter of the rows, and waits for all of them.
func inBands(work func(firstRow, endRow int)) {
	var wg sync.WaitGroup
	for t := range threads {
		wg.Go(func() { work(t*height/threads, (t+1)*height/threads) })
	}
	wg.Wait()
}

// grid holds the cells row by row.
type grid []float64

func (g grid) row(y int) []float64 { return g[y*width : (y+1)*width] }

func (g grid) start(plates []plate, firstRow, endRow int) {
	for y := firstRow; y < endRow; y++ {
		row := g.row(y)
		for x := range row {
			row[x] = ambient
		}
	}
	for _, p := range plates {
		for y := max(p.top, firstRow); y < min(p.top+p.height, endRow); y++ {
			covered := g.row(y)[p.left : p.left+p.width]
			for x := range covered {
				covered[x] = p.temperature
			}
		}
	}
}

func step(from, to, conductivity grid, firstRow, endRow int) {
	for y := firstRow; y < endRow; y++ {
		row, next := from.row(y), to.row(y)
		if y == 0 || y == height-1 {
			copy(next, row)
			continue
		}
		above, below, conducts := from.row(y-1), from.row(y+1), conductivity.row(y)
		next[0] = row[0]
		next[width-1] = row[width-1]
		for x := 1; x < width-1; x++ {
			heat := row[x]
			neighbours := above[x] + below[x] + row[x-1] + row[x+1]
			next[x] = heat + float64(conducts[x]*(neighbours-float64(4*heat)))
		}
	}
}

func main() {
	conductivity := make(grid, width*height)
	setup := lib.NewRng(1)
	for cell := range conductivity {
		conductivity[cell] = 0.05 + float64(0.2*setup.Float())
	}
	from, to := make(grid, width*height), make(grid, width*height)
	rowSums := make([]float64, height)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		plates := make([]plate, plateCount)
		for n := range plates {
			plates[n] = drawPlate(rng)
		}
		inBands(func(firstRow, endRow int) { from.start(plates, firstRow, endRow) })
		for range steps {
			inBands(func(firstRow, endRow int) { step(from, to, conductivity, firstRow, endRow) })
			from, to = to, from
		}
		inBands(func(firstRow, endRow int) {
			for y := firstRow; y < endRow; y++ {
				sum := 0.0
				for _, heat := range from.row(y) {
					sum += heat
				}
				rowSums[y] = sum
			}
		})

		hash := lib.NewHash()
		for _, sum := range rowSums {
			hash.AddFloat(sum)
		}
		for cell := 0; cell < len(from); cell += sampleEvery {
			hash.AddFloat(from[cell])
		}
		return hash.Value()
	})
}
