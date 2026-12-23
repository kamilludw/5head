package main

import (
	"cmp"
	"fmt"
	"slices"

	lib "fivehead/lib/go"
)

const (
	screenCount  = 8000
	blockHours   = 4
	combinations = 16
)

var blocks = [...]string{"00-04", "04-08", "08-12", "12-16", "16-20", "20-24"}

// cell is one screen in one block of hours.
type cell struct {
	country, venue, size, block string
	floorCents                  int
	impressions                 int
}

type sale struct {
	*cell
	sold, revenueCents int
}

type group struct {
	cells, impressions, sold, revenueCents, highestFloor int
}

type line struct {
	group
	key                             string
	fill, perThousand, runningShare float64
}

func makeCells() []cell {
	var cells []cell
	pool := lib.MakePool(screenCount, 9)
	for i := range pool {
		s := &pool[i]
		var totals [len(blocks)]int
		for hour, impressions := range lib.HourlyImpressions(s) {
			totals[hour%24/blockHours] += int(impressions)
		}
		size := fmt.Sprintf("%dx%d", s.Width, s.Height)
		for b, impressions := range totals {
			if impressions > 0 {
				cells = append(cells, cell{s.Country, s.Venue, size, blocks[b], s.FloorCents, impressions})
			}
		}
	}
	return cells
}

func sell(rng *lib.Rng, cells []cell) []sale {
	maxFloor := 800 + rng.Below(1200)
	busy := 20 + rng.Below(60)
	var sales []sale
	for i := range cells {
		c := &cells[i]
		if c.floorCents > maxFloor {
			continue
		}
		share := min(busy+rng.Below(41), 100)
		sold := c.impressions * share / 100
		sales = append(sales, sale{c, sold, sold * c.floorCents / 1000})
	}
	return sales
}

// key returns the group the cell belongs to in the combination mask.
func (c *cell) key(mask int) string {
	country, venue, size, block := "*", "*", "*", "*"
	if mask&8 != 0 {
		country = c.country
	}
	if mask&4 != 0 {
		venue = c.venue
	}
	if mask&2 != 0 {
		size = c.size
	}
	if mask&1 != 0 {
		block = c.block
	}
	return country + "|" + venue + "|" + size + "|" + block
}

// rollUp returns one map of groups per combination.
func rollUp(sales []sale) []map[string]*group {
	cube := make([]map[string]*group, combinations)
	for mask := range cube {
		cube[mask] = map[string]*group{}
	}
	for _, s := range sales {
		for mask, groups := range cube {
			key := s.key(mask)
			g := groups[key]
			if g == nil {
				g = &group{}
				groups[key] = g
			}
			g.cells++
			g.impressions += s.impressions
			g.sold += s.sold
			g.revenueCents += s.revenueCents
			g.highestFloor = max(g.highestFloor, s.floorCents)
		}
	}
	return cube
}

func report(cube []map[string]*group) []line {
	var lines []line
	for _, groups := range cube {
		sorted := make([]line, 0, len(groups))
		total := 0
		for key, g := range groups {
			sorted = append(sorted, line{group: *g, key: key})
			total += g.revenueCents
		}
		slices.SortFunc(sorted, func(a, b line) int {
			return cmp.Or(cmp.Compare(b.revenueCents, a.revenueCents), cmp.Compare(a.key, b.key))
		})
		running := 0
		for i := range sorted {
			l := &sorted[i]
			running += l.revenueCents
			l.fill = float64(l.sold) / float64(l.impressions)
			if l.sold > 0 {
				l.perThousand = float64(l.revenueCents*1000) / float64(l.sold)
			}
			if total > 0 {
				l.runningShare = float64(running) / float64(total)
			}
		}
		lines = append(lines, sorted...)
	}
	return lines
}

func main() {
	cells := makeCells()

	lib.Run(func(i int) uint32 {
		lines := report(rollUp(sell(lib.NewRng(uint32(i)), cells)))
		hash := lib.NewHash()
		hash.AddInt(len(lines))
		for i := range lines {
			l := &lines[i]
			hash.AddString(l.key)
			hash.AddInt(l.cells)
			hash.AddInt(l.impressions)
			hash.AddInt(l.sold)
			hash.AddInt(l.revenueCents)
			hash.AddInt(l.highestFloor)
			hash.AddFloat(l.fill)
			hash.AddFloat(l.perThousand)
			hash.AddFloat(l.runningShare)
		}
		return hash.Value()
	})
}
