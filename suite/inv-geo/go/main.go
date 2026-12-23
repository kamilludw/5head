package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	poolSize = 100_000
	searches = 4000

	minLat      = 36.0
	minLon      = -10.0
	cellDegrees = 0.05
	rows        = 600
	columns     = 800

	earthKm = 6371.0088
	radian  = 0.017453292519943295
)

type vector struct{ x, y, z float64 }

type point struct {
	vector
	id          int
	lat, lon    float64
	floorCents  int
	impressions int
}

type centre struct {
	vector
	row, column int
	cosLat      float64
}

type hit struct {
	point    *point
	distance float64
}

func toVector(lat, lon float64) vector {
	cosLat := lib.Cos(lat * radian)
	return vector{
		x: float64(cosLat * lib.Cos(lon*radian)),
		y: float64(cosLat * lib.Sin(lon*radian)),
		z: lib.Sin(lat * radian),
	}
}

func rowOf(lat float64) int    { return int(math.Floor((lat - minLat) / cellDegrees)) }
func columnOf(lon float64) int { return int(math.Floor((lon - minLon) / cellDegrees)) }

func toCentre(lat, lon float64) centre {
	return centre{toVector(lat, lon), rowOf(lat), columnOf(lon), lib.Cos(lat * radian)}
}

// distanceBetween returns the squared chord; all distances here are, until they are shown.
func distanceBetween(a, b *vector) float64 {
	dx := a.x - b.x
	dy := a.y - b.y
	dz := a.z - b.z
	return float64(dx*dx) + float64(dy*dy) + float64(dz*dz)
}

func fromKm(km float64) float64 {
	chord := 2 * lib.Sin(km/(2*earthKm))
	return chord * chord
}

func toKm(distance float64) float64 {
	half := math.Sqrt(distance) / 2
	square := float64(half * half)
	return float64(2 * earthKm * half * (1 + float64(square*(1.0/6+float64(square*(3.0/40))))))
}

// ringDistance returns the least distance of any point in this ring or a later one.
func ringDistance(c *centre, ring int) float64 {
	if ring < 2 {
		return 0
	}
	chord := c.cosLat * lib.Sin(float64(ring-1)*cellDegrees*radian)
	return chord * chord
}

// grid holds points[starts[c]:starts[c+1]] in cell c.
type grid struct {
	starts []int32
	points []*point
}

func newGrid(points []*point) *grid {
	starts := make([]int32, rows*columns+1)
	cells := make([]int32, len(points))
	for i, p := range points {
		cell := int32(rowOf(p.lat)*columns + columnOf(p.lon))
		cells[i] = cell
		starts[cell]++
	}
	// Counts become ends; filling from the back then turns the ends into starts.
	end := int32(0)
	for cell := range starts {
		end += starts[cell]
		starts[cell] = end
	}
	sorted := make([]*point, len(points))
	for i, p := range slices.Backward(points) {
		starts[cells[i]]--
		sorted[starts[cells[i]]] = p
	}
	return &grid{starts, sorted}
}

func (g *grid) within(c *centre, km float64) []hit {
	limit := fromKm(km)
	var hits []hit
	for ring := 0; ring < columns && ringDistance(c, ring) <= limit; ring++ {
		g.visitRing(c, ring, func(p *point) {
			distance := distanceBetween(&c.vector, &p.vector)
			if distance <= limit {
				hits = append(hits, hit{p, distance})
			}
		})
	}
	return hits
}

// nearest returns the nearest first.
func (g *grid) nearest(c *centre, k int) []hit {
	var hits []hit
	limit := func() float64 {
		if len(hits) < k {
			return math.Inf(1)
		}
		return hits[k-1].distance
	}
	for ring := 0; ring < columns && ringDistance(c, ring) <= limit(); ring++ {
		g.visitRing(c, ring, func(p *point) {
			distance := distanceBetween(&c.vector, &p.vector)
			if distance <= limit() {
				hits = insert(hits, hit{p, distance}, k)
			}
		})
	}
	return hits
}

func (g *grid) visitRing(c *centre, ring int, visit func(*point)) {
	top, bottom := c.row-ring, c.row+ring
	left, right := c.column-ring, c.column+ring
	for row := max(top, 0); row <= min(bottom, rows-1); row++ {
		if row == top || row == bottom {
			g.visitCells(row, max(left, 0), min(right, columns-1), visit)
			continue
		}
		if left >= 0 {
			g.visitCells(row, left, left, visit)
		}
		if right < columns {
			g.visitCells(row, right, right, visit)
		}
	}
}

func (g *grid) visitCells(row, first, last int, visit func(*point)) {
	from, to := g.starts[row*columns+first], g.starts[row*columns+last+1]
	for _, p := range g.points[from:to] {
		visit(p)
	}
}

func (h hit) isNearer(other hit) bool {
	return h.distance < other.distance || h.distance == other.distance && h.point.id < other.point.id
}

// insert keeps hits sorted and no longer than k.
func insert(hits []hit, h hit, k int) []hit {
	at := len(hits)
	for at > 0 && h.isNearer(hits[at-1]) {
		at--
	}
	hits = slices.Insert(hits, at, h)
	return hits[:min(len(hits), k)]
}

func drawCentre(rng *lib.Rng, points []point) centre {
	if rng.Below(8) == 0 {
		lat := minLat + float64(rng.Float()*30)
		return toCentre(lat, minLon+float64(rng.Float()*40))
	}
	near := &points[rng.Below(poolSize)]
	lat := near.lat + float64((rng.Float()-0.5)*0.1)
	return toCentre(lat, near.lon+float64((rng.Float()-0.5)*0.1))
}

func main() {
	points := make([]point, poolSize)
	for i, s := range lib.MakePool(poolSize, 3) {
		points[i] = point{toVector(s.Lat, s.Lon), s.ID, s.Lat, s.Lon, s.FloorCents, s.WeeklyImpressions}
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		maxFloor := 800 + rng.Below(1200)
		var allowed []*point
		for j := range points {
			if points[j].floorCents <= maxFloor {
				allowed = append(allowed, &points[j])
			}
		}
		grid := newGrid(allowed)
		hash := lib.NewHash()
		for range searches {
			c := drawCentre(rng, points)
			km := 0.5 + float64(rng.Float()*4.5)
			k := 5 + rng.Below(16)

			around := grid.within(&c, km)
			impressions := 0
			totalKm := 0.0
			for _, h := range around {
				impressions += h.point.impressions
				totalKm += toKm(h.distance)
			}
			hash.AddInt(len(around))
			hash.AddInt(impressions)
			hash.AddFloat(totalKm)
			for _, h := range grid.nearest(&c, k) {
				hash.AddInt(h.point.id)
				hash.AddFloat(toKm(h.distance))
			}
		}
		return hash.Value()
	})
}
