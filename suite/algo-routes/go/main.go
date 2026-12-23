package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	tours      = 8
	stopCount  = 250
	minScreens = 300
	moveLimit  = 120
	longestRun = 3

	metresPerDegree = 111_320
	radian          = 0.017453292519943295
)

// stop is a screen and its place in metres from the first screen of its city.
type stop struct{ id, x, y int }

func toStops(screens []lib.Screen) []stop {
	lat0, lon0 := screens[0].Lat, screens[0].Lon
	cosLat := lib.Cos(lat0 * radian)
	stops := make([]stop, len(screens))
	for n, s := range screens {
		stops[n] = stop{
			id: s.ID,
			x:  int(math.Floor(float64((s.Lon-lon0)*metresPerDegree*cosLat) + 0.5)),
			y:  int(math.Floor(float64((s.Lat-lat0)*metresPerDegree) + 0.5)),
		}
	}
	return stops
}

func makeCities() [][]stop {
	var names []string
	byCity := make(map[string][]lib.Screen)
	for _, s := range lib.MakePool(20_000, 3) {
		if byCity[s.City] == nil {
			names = append(names, s.City)
		}
		byCity[s.City] = append(byCity[s.City], s)
	}
	var cities [][]stop
	for _, name := range names {
		if screens := byCity[name]; len(screens) >= minScreens {
			cities = append(cities, toStops(screens))
		}
	}
	return cities
}

func drawStops(rng *lib.Rng, city []stop) []stop {
	stops := slices.Clone(city)
	for n := range stopCount {
		other := n + rng.Below(len(stops)-n)
		stops[n], stops[other] = stops[other], stops[n]
	}
	return stops[:stopCount]
}

type distances struct {
	size   int
	metres []int32
}

func newDistances(stops []stop) *distances {
	d := &distances{len(stops), make([]int32, len(stops)*len(stops))}
	for a, from := range stops {
		for b, to := range stops {
			dx, dy := from.x-to.x, from.y-to.y
			d.metres[a*d.size+b] = int32(math.Floor(math.Sqrt(float64(dx*dx+dy*dy)) + 0.5))
		}
	}
	return d
}

func (d *distances) between(a, b int) int { return int(d.metres[a*d.size+b]) }

func nearestNeighbour(d *distances) []int {
	order := make([]int, d.size)
	isVisited := make([]bool, d.size)
	isVisited[0] = true
	for n := 1; n < d.size; n++ {
		nearest, least := -1, math.MaxInt
		for stop := range d.size {
			if isVisited[stop] {
				continue
			}
			if metres := d.between(order[n-1], stop); metres < least {
				nearest, least = stop, metres
			}
		}
		order[n] = nearest
		isVisited[nearest] = true
	}
	return order
}

// tour is closed, and improved step by step.
type tour struct {
	order       []int // the first stop never moves
	twoOptMoves int
	orOptMoves  int
	distances   *distances
}

func newTour(d *distances) *tour { return &tour{order: nearestNeighbour(d), distances: d} }

func (t *tour) length() int {
	metres := 0
	for i := range t.order {
		metres += t.distances.between(t.at(i), t.at(i+1))
	}
	return metres
}

func (t *tour) improve() {
	for {
		before := t.moves()
		t.twoOpt()
		t.orOpt()
		if t.moves() == before || t.moves() == moveLimit {
			return
		}
	}
}

func (t *tour) moves() int { return t.twoOptMoves + t.orOptMoves }

// at returns the stop at a position; the last is followed by the first.
func (t *tour) at(position int) int {
	if position == len(t.order) {
		return t.order[0]
	}
	return t.order[position]
}

func (t *tour) reverse(from, end int) { slices.Reverse(t.order[from:end]) }

func (t *tour) twoOpt() {
	d := t.distances
	for i := range t.order {
		for j := i + 2; j < len(t.order); j++ {
			if t.moves() == moveLimit {
				return
			}
			a, b := t.at(i), t.at(i+1)
			c, e := t.at(j), t.at(j+1)
			now := d.between(a, b) + d.between(c, e)
			if d.between(a, c)+d.between(b, e) >= now {
				continue
			}
			t.reverse(i+1, j+1)
			t.twoOptMoves++
		}
	}
}

func (t *tour) orOpt() {
	for length := 1; length <= longestRun; length++ {
		for start := 1; start+length <= len(t.order); start++ {
			if t.moves() == moveLimit {
				return
			}
			if t.moveRun(start, length) {
				t.orOptMoves++
			}
		}
	}
}

// moveRun moves the run to where it adds least to the tour, if that is a gain.
func (t *tour) moveRun(start, length int) bool {
	d := t.distances
	end := start + length
	before, first := t.at(start-1), t.at(start)
	last, after := t.at(end-1), t.at(end)
	saved := d.between(before, first) + d.between(last, after) - d.between(before, after)

	least, target, isTurned := saved, -1, false
	for i := range t.order {
		if i >= start-1 && i < end {
			continue
		}
		from, to := t.at(i), t.at(i+1)
		leg := d.between(from, to)
		if added := d.between(from, first) + d.between(last, to) - leg; added < least {
			least, target, isTurned = added, i, false
		}
		if added := d.between(from, last) + d.between(first, to) - leg; added < least {
			least, target, isTurned = added, i, true
		}
	}
	if target == -1 {
		return false
	}

	// Turning the run and what it passes over swaps the two, but leaves both backwards.
	if target < start {
		landing := target + 1
		t.reverse(landing, end)
		t.reverse(landing+length, end)
		if !isTurned {
			t.reverse(landing, landing+length)
		}
	} else {
		landing := target + 1 - length
		t.reverse(start, target+1)
		t.reverse(start, landing)
		if !isTurned {
			t.reverse(landing, target+1)
		}
	}
	return true
}

func main() {
	cities := makeCities()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range tours {
			stops := drawStops(rng, cities[rng.Below(len(cities))])
			t := newTour(newDistances(stops))
			hash.AddInt(t.length())
			t.improve()
			hash.AddInt(t.twoOptMoves)
			hash.AddInt(t.orOptMoves)
			hash.AddInt(t.length())
			for _, stop := range t.order {
				hash.AddInt(stops[stop].id)
			}
		}
		return hash.Value()
	})
}
