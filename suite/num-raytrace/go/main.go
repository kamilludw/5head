package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	width           = 256
	height          = 192
	sphereCount     = 40
	lightCount      = 2
	reflectionDepth = 3

	near    = 1e-6
	far     = 1000.0
	ambient = 0.1
)

type vector struct{ x, y, z float64 }

func (v vector) plus(w vector) vector  { return vector{v.x + w.x, v.y + w.y, v.z + w.z} }
func (v vector) minus(w vector) vector { return vector{v.x - w.x, v.y - w.y, v.z - w.z} }
func (v vector) times(k float64) vector {
	return vector{float64(v.x * k), float64(v.y * k), float64(v.z * k)}
}
func (v vector) dot(w vector) float64 {
	return float64(v.x*w.x) + float64(v.y*w.y) + float64(v.z*w.z)
}
func (v vector) length() float64 { return math.Sqrt(v.dot(v)) }
func (v vector) unit() vector    { return v.times(1 / v.length()) }

type ray struct{ origin, direction vector }

type material struct {
	colour   vector
	reflects float64
}

type sphere struct {
	centre   vector
	radius   float64
	material material
}

type light struct {
	position   vector
	brightness float64
}

type scene struct {
	camera  vector
	spheres []sphere
	lights  []light
}

type hit struct {
	point, normal vector
	material      *material
}

var (
	up          = vector{0, 1, 0}
	white       = vector{1, 1, 1}
	horizon     = vector{0.8, 0.85, 0.9}
	zenith      = vector{0.25, 0.45, 0.8}
	lightSquare = material{vector{0.9, 0.9, 0.85}, 0.2}
	darkSquare  = material{vector{0.15, 0.2, 0.25}, 0.2}
)

// distanceToSphere returns infinity if the ray misses.
func (r *ray) distanceToSphere(s *sphere) float64 {
	fromCentre := r.origin.minus(s.centre)
	b := fromCentre.dot(r.direction)
	c := fromCentre.dot(fromCentre) - float64(s.radius*s.radius)
	discriminant := float64(b*b) - c
	if discriminant < 0 {
		return math.Inf(1)
	}
	root := math.Sqrt(discriminant)
	if -b-root > near {
		return -b - root
	}
	if -b+root > near {
		return -b + root
	}
	return math.Inf(1)
}

func (r *ray) distanceToFloor() float64 {
	if r.direction.y >= 0 {
		return math.Inf(1)
	}
	distance := -r.origin.y / r.direction.y
	if distance > near {
		return distance
	}
	return math.Inf(1)
}

func (s *scene) findHit(r *ray) (hit, bool) {
	nearest := far
	var found *sphere
	for i := range s.spheres {
		distance := r.distanceToSphere(&s.spheres[i])
		if distance < nearest {
			nearest = distance
			found = &s.spheres[i]
		}
	}
	if toFloor := r.distanceToFloor(); toFloor < nearest {
		point := r.origin.plus(r.direction.times(toFloor))
		square := &darkSquare
		if int(math.Floor(point.x)+math.Floor(point.z))&1 == 0 {
			square = &lightSquare
		}
		return hit{point, up, square}, true
	}
	if found == nil {
		return hit{}, false
	}
	point := r.origin.plus(r.direction.times(nearest))
	return hit{point, point.minus(found.centre).unit(), &found.material}, true
}

func skyColour(direction vector) vector {
	height := max(direction.y, 0)
	return horizon.times(1 - height).plus(zenith.times(height))
}

func (s *scene) isShadowed(r *ray, distance float64) bool {
	for i := range s.spheres {
		if r.distanceToSphere(&s.spheres[i]) < distance {
			return true
		}
	}
	return false
}

// shade returns the light that falls on the point and comes back to the eye without reflections.
func (s *scene) shade(h *hit, reflected vector) vector {
	diffuse := ambient
	highlight := 0.0
	for _, l := range s.lights {
		toLight := l.position.minus(h.point)
		distance := toLight.length()
		direction := toLight.times(1 / distance)
		facing := h.normal.dot(direction)
		if facing <= 0 || s.isShadowed(&ray{h.point, direction}, distance) {
			continue
		}
		diffuse += float64(l.brightness * facing)
		shine := max(reflected.dot(direction), 0)
		for power := 1; power < 32; power *= 2 {
			shine *= shine
		}
		highlight += float64(l.brightness * shine)
	}
	return h.material.colour.times(diffuse).plus(white.times(highlight))
}

func (s *scene) trace(r *ray, reflections int) vector {
	h, ok := s.findHit(r)
	if !ok {
		return skyColour(r.direction)
	}
	reflected := r.direction.minus(h.normal.times(2 * r.direction.dot(h.normal)))
	own := s.shade(&h, reflected)
	if reflections == 0 {
		return own
	}
	seen := s.trace(&ray{h.point, reflected}, reflections-1)
	return own.times(1 - h.material.reflects).plus(seen.times(h.material.reflects))
}

func (s *scene) rayThrough(column, row int) ray {
	x := (2*(float64(column)+0.5)/width - 1) * 0.8
	y := float64((1-2*(float64(row)+0.5)/height)*0.6) - 0.15
	return ray{s.camera, vector{x, y, 1}.unit()}
}

func toByte(channel float64) uint32 {
	return uint32(math.Floor(float64(math.Sqrt(min(channel, 1))*255) + 0.5))
}

func makeSphere(rng *lib.Rng) sphere {
	radius := 0.3 + float64(rng.Float()*0.9)
	s := sphere{
		centre: vector{
			x: float64(rng.Float()*16) - 8,
			y: radius + float64(rng.Float()*2),
			z: float64(rng.Float()*16) - 4,
		},
		radius: radius,
		material: material{
			colour: vector{
				x: 0.2 + float64(rng.Float()*0.8),
				y: 0.2 + float64(rng.Float()*0.8),
				z: 0.2 + float64(rng.Float()*0.8),
			},
			reflects: 0.1,
		},
	}
	if rng.Below(3) == 0 {
		s.material.reflects = 0.7
	}
	return s
}

func makeLight(rng *lib.Rng) light {
	return light{
		position: vector{
			x: float64(rng.Float()*20) - 10,
			y: 6 + float64(rng.Float()*6),
			z: float64(rng.Float()*10) - 10,
		},
		brightness: 0.4 + float64(rng.Float()*0.3),
	}
}

func makeScene(rng *lib.Rng) *scene {
	s := &scene{
		camera:  vector{float64(rng.Float()*4) - 2, 2.5, -9},
		spheres: make([]sphere, sphereCount),
		lights:  make([]light, lightCount),
	}
	for i := range s.spheres {
		s.spheres[i] = makeSphere(rng)
	}
	for i := range s.lights {
		s.lights[i] = makeLight(rng)
	}
	return s
}

func main() {
	lib.Run(func(i int) uint32 {
		s := makeScene(lib.NewRng(uint32(i)))
		hash := lib.NewHash()
		var total vector
		for row := range height {
			for column := range width {
				r := s.rayThrough(column, row)
				colour := s.trace(&r, reflectionDepth)
				total = total.plus(colour)
				hash.Add(toByte(colour.x)<<16 | toByte(colour.y)<<8 | toByte(colour.z))
			}
		}
		hash.AddFloat(total.x)
		hash.AddFloat(total.y)
		hash.AddFloat(total.z)
		return hash.Value()
	})
}
