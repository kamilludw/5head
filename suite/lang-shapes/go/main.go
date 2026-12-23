package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	shapeCount = 300_000
	driftCount = 64
	samples    = 200_000
	world      = 4000.0
	windowSize = 2000.0
	pi         = float64(3.141592653589793)
)

type kind int

const (
	kindRectangle kind = iota
	kindCircle
	kindEllipse
	kindTriangle
	kindRing
	kindCapsule
	kindRoundedRectangle
	kindPolygon
	kindCount
)

type point struct{ x, y float64 }

func (p *point) moveBy(dx, dy float64) {
	p.x += dx
	p.y += dy
}

type bounds struct{ minX, minY, maxX, maxY float64 }

type shape interface {
	kind() kind
	area() float64
	bounds() bounds
	contains(x, y float64) bool
	moveBy(dx, dy float64)
}

type rectangle struct {
	point
	width, height float64
}

func (r *rectangle) kind() kind    { return kindRectangle }
func (r *rectangle) area() float64 { return float64(r.width * r.height) }

func (r *rectangle) bounds() bounds {
	return bounds{r.x, r.y, r.x + r.width, r.y + r.height}
}

func (r *rectangle) contains(x, y float64) bool {
	return x >= r.x && x <= r.x+r.width && y >= r.y && y <= r.y+r.height
}

type circle struct {
	point
	radius float64
}

func (c *circle) kind() kind    { return kindCircle }
func (c *circle) area() float64 { return float64(pi * c.radius * c.radius) }

func (c *circle) bounds() bounds {
	return bounds{c.x - c.radius, c.y - c.radius, c.x + c.radius, c.y + c.radius}
}

func (c *circle) contains(x, y float64) bool {
	dx, dy := x-c.x, y-c.y
	return float64(dx*dx)+float64(dy*dy) <= c.radius*c.radius
}

type ellipse struct {
	point
	radiusX, radiusY float64
}

func (e *ellipse) kind() kind    { return kindEllipse }
func (e *ellipse) area() float64 { return float64(pi * e.radiusX * e.radiusY) }

func (e *ellipse) bounds() bounds {
	return bounds{e.x - e.radiusX, e.y - e.radiusY, e.x + e.radiusX, e.y + e.radiusY}
}

func (e *ellipse) contains(x, y float64) bool {
	dx, dy := (x-e.x)/e.radiusX, (y-e.y)/e.radiusY
	return float64(dx*dx)+float64(dy*dy) <= 1
}

type triangle struct{ a, b, c point }

// cross returns twice the signed area of the triangle a, b, (x, y).
func cross(a, b *point, x, y float64) float64 {
	return float64((b.x-a.x)*(y-a.y)) - float64((b.y-a.y)*(x-a.x))
}

func (t *triangle) kind() kind    { return kindTriangle }
func (t *triangle) area() float64 { return math.Abs(cross(&t.a, &t.b, t.c.x, t.c.y)) / 2 }

func (t *triangle) bounds() bounds {
	return bounds{
		minX: min(t.a.x, t.b.x, t.c.x),
		minY: min(t.a.y, t.b.y, t.c.y),
		maxX: max(t.a.x, t.b.x, t.c.x),
		maxY: max(t.a.y, t.b.y, t.c.y),
	}
}

func (t *triangle) contains(x, y float64) bool {
	ab := cross(&t.a, &t.b, x, y)
	bc := cross(&t.b, &t.c, x, y)
	ca := cross(&t.c, &t.a, x, y)
	return ab >= 0 && bc >= 0 && ca >= 0 || ab <= 0 && bc <= 0 && ca <= 0
}

func (t *triangle) moveBy(dx, dy float64) {
	t.a.moveBy(dx, dy)
	t.b.moveBy(dx, dy)
	t.c.moveBy(dx, dy)
}

type ring struct {
	point
	outer, inner float64
}

func (r *ring) kind() kind { return kindRing }

func (r *ring) area() float64 {
	return float64(pi * (float64(r.outer*r.outer) - float64(r.inner*r.inner)))
}

func (r *ring) bounds() bounds {
	return bounds{r.x - r.outer, r.y - r.outer, r.x + r.outer, r.y + r.outer}
}

func (r *ring) contains(x, y float64) bool {
	dx, dy := x-r.x, y-r.y
	square := float64(dx*dx) + float64(dy*dy)
	return square <= r.outer*r.outer && square >= r.inner*r.inner
}

type capsule struct {
	point
	// From one end of the segment to the other; never negative.
	alongX, alongY float64
	radius         float64
}

func (c *capsule) kind() kind { return kindCapsule }

func (c *capsule) area() float64 {
	length := math.Sqrt(float64(c.alongX*c.alongX) + float64(c.alongY*c.alongY))
	return float64(pi*c.radius*c.radius) + float64(2*c.radius*length)
}

func (c *capsule) bounds() bounds {
	return bounds{c.x - c.radius, c.y - c.radius, c.x + c.alongX + c.radius, c.y + c.alongY + c.radius}
}

func (c *capsule) contains(x, y float64) bool {
	dx, dy := x-c.x, y-c.y
	t := (float64(dx*c.alongX) + float64(dy*c.alongY)) / (float64(c.alongX*c.alongX) + float64(c.alongY*c.alongY))
	nearest := min(max(t, 0), 1)
	awayX := dx - float64(nearest*c.alongX)
	awayY := dy - float64(nearest*c.alongY)
	return float64(awayX*awayX)+float64(awayY*awayY) <= c.radius*c.radius
}

type roundedRectangle struct {
	point
	width, height float64
	corner        float64
}

func (r *roundedRectangle) kind() kind { return kindRoundedRectangle }

func (r *roundedRectangle) area() float64 {
	return float64(r.width*r.height) - float64((4-pi)*r.corner*r.corner)
}

func (r *roundedRectangle) bounds() bounds {
	return bounds{r.x, r.y, r.x + r.width, r.y + r.height}
}

// contains asks for a point within corner of the rectangle that the centres of the four corner circles span.
func (r *roundedRectangle) contains(x, y float64) bool {
	dx := max(r.x+r.corner-x, 0, x-(r.x+r.width-r.corner))
	dy := max(r.y+r.corner-y, 0, y-(r.y+r.height-r.corner))
	return float64(dx*dx)+float64(dy*dy) <= r.corner*r.corner
}

type polygon struct{ corners []point }

func (p *polygon) kind() kind { return kindPolygon }

func (p *polygon) area() float64 {
	sum := 0.0
	last := &p.corners[len(p.corners)-1]
	for i := range p.corners {
		corner := &p.corners[i]
		sum += float64(last.x*corner.y) - float64(corner.x*last.y)
		last = corner
	}
	return math.Abs(sum) / 2
}

func (p *polygon) bounds() bounds {
	box := bounds{math.Inf(1), math.Inf(1), math.Inf(-1), math.Inf(-1)}
	for _, corner := range p.corners {
		box.minX = min(box.minX, corner.x)
		box.minY = min(box.minY, corner.y)
		box.maxX = max(box.maxX, corner.x)
		box.maxY = max(box.maxY, corner.y)
	}
	return box
}

func (p *polygon) contains(x, y float64) bool {
	inside := false
	last := &p.corners[len(p.corners)-1]
	for i := range p.corners {
		corner := &p.corners[i]
		if (corner.y > y) != (last.y > y) &&
			x < float64((last.x-corner.x)*(y-corner.y))/(last.y-corner.y)+corner.x {
			inside = !inside
		}
		last = corner
	}
	return inside
}

func (p *polygon) moveBy(dx, dy float64) {
	for i := range p.corners {
		p.corners[i].moveBy(dx, dy)
	}
}

func drawSize(rng *lib.Rng) float64 { return 4 + float64(rng.Float()*36) }

func drawShape(rng *lib.Rng) shape {
	k := kind(rng.Below(int(kindCount)))
	x := float64(rng.Float() * world)
	y := float64(rng.Float() * world)
	at := point{x, y}
	switch k {
	case kindRectangle:
		width := drawSize(rng)
		height := drawSize(rng)
		return &rectangle{at, width, height}
	case kindCircle:
		return &circle{at, drawSize(rng)}
	case kindEllipse:
		radiusX := drawSize(rng)
		radiusY := drawSize(rng)
		return &ellipse{at, radiusX, radiusY}
	case kindTriangle:
		var s [4]float64
		for n := range s {
			s[n] = drawSize(rng)
		}
		return &triangle{at, point{x + s[0], y + s[1]}, point{x - s[2], y + s[3]}}
	case kindRing:
		outer := drawSize(rng)
		return &ring{at, outer, float64(outer * rng.Float())}
	case kindCapsule:
		alongX := drawSize(rng)
		alongY := drawSize(rng)
		return &capsule{at, alongX, alongY, drawSize(rng) / 2}
	case kindRoundedRectangle:
		width := drawSize(rng)
		height := drawSize(rng)
		return &roundedRectangle{at, width, height, float64(rng.Float()*min(width, height)) / 2}
	default:
		corners := make([]point, 5+rng.Below(4))
		for n := range corners {
			angle := float64(n) / float64(len(corners)) * 2 * pi
			distance := drawSize(rng)
			corners[n] = point{x + float64(distance*lib.Cos(angle)), y + float64(distance*lib.Sin(angle))}
		}
		return &polygon{corners}
	}
}

func (b bounds) overlaps(other bounds) bool {
	return b.minX <= other.maxX && b.maxX >= other.minX && b.minY <= other.maxY && b.maxY >= other.minY
}

func main() {
	setup := lib.NewRng(11)
	shapes := make([]shape, shapeCount)
	for i := range shapes {
		shapes[i] = drawShape(setup)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		var drifts [driftCount]struct{ dx, dy float64 }
		for n := range drifts {
			drifts[n].dx = float64((rng.Float() - 0.5) * 8)
			drifts[n].dy = float64((rng.Float() - 0.5) * 8)
		}
		minX := float64(rng.Float() * windowSize)
		minY := float64(rng.Float() * windowSize)
		window := bounds{minX, minY, minX + windowSize, minY + windowSize}
		var totals [kindCount]struct {
			count int
			area  float64
			hits  int
		}

		for j, s := range shapes {
			drift := &drifts[j%driftCount]
			s.moveBy(drift.dx, drift.dy)
			if !s.bounds().overlaps(window) {
				continue
			}
			total := &totals[s.kind()]
			total.count++
			total.area += s.area()
		}

		for range samples {
			s := shapes[rng.Below(shapeCount)]
			box := s.bounds()
			x := box.minX + float64(rng.Float()*(box.maxX-box.minX))
			y := box.minY + float64(rng.Float()*(box.maxY-box.minY))
			if s.contains(x, y) {
				totals[s.kind()].hits++
			}
		}

		hash := lib.NewHash()
		for _, total := range totals {
			hash.AddInt(total.count)
			hash.AddFloat(total.area)
			hash.AddInt(total.hits)
		}
		return hash.Value()
	})
}
