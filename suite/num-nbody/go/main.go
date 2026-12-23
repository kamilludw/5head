package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	bodyCount = 300
	steps     = 80
	dt        = 0.001
	softening = 0.01
)

type body struct {
	x, y, z    float64
	vx, vy, vz float64
	mass       float64
}

func makeBodies(rng *lib.Rng) []body {
	bodies := make([]body, bodyCount)
	for i := range bodies {
		bodies[i] = body{
			x:    float64(rng.Float()*20) - 10,
			y:    float64(rng.Float()*20) - 10,
			z:    float64(rng.Float()*20) - 10,
			vx:   rng.Float() - 0.5,
			vy:   rng.Float() - 0.5,
			vz:   rng.Float() - 0.5,
			mass: 0.1 + rng.Float(),
		}
	}
	var px, py, pz float64
	for _, b := range bodies {
		px += float64(b.vx * b.mass)
		py += float64(b.vy * b.mass)
		pz += float64(b.vz * b.mass)
	}
	first := &bodies[0]
	first.vx -= px / first.mass
	first.vy -= py / first.mass
	first.vz -= pz / first.mass
	return bodies
}

func advance(bodies []body) {
	for i := range bodies {
		a := &bodies[i]
		for j := i + 1; j < len(bodies); j++ {
			b := &bodies[j]
			dx := a.x - b.x
			dy := a.y - b.y
			dz := a.z - b.z
			d2 := float64(dx*dx) + float64(dy*dy) + float64(dz*dz) + softening
			pull := dt / (d2 * math.Sqrt(d2))
			a.vx -= float64(dx * b.mass * pull)
			a.vy -= float64(dy * b.mass * pull)
			a.vz -= float64(dz * b.mass * pull)
			b.vx += float64(dx * a.mass * pull)
			b.vy += float64(dy * a.mass * pull)
			b.vz += float64(dz * a.mass * pull)
		}
	}
	for i := range bodies {
		b := &bodies[i]
		b.x += float64(dt * b.vx)
		b.y += float64(dt * b.vy)
		b.z += float64(dt * b.vz)
	}
}

func energy(bodies []body) float64 {
	sum := 0.0
	for i := range bodies {
		a := &bodies[i]
		sum += float64(0.5 * a.mass * (float64(a.vx*a.vx) + float64(a.vy*a.vy) + float64(a.vz*a.vz)))
		for j := i + 1; j < len(bodies); j++ {
			b := &bodies[j]
			dx := a.x - b.x
			dy := a.y - b.y
			dz := a.z - b.z
			sum -= a.mass * b.mass / math.Sqrt(float64(dx*dx)+float64(dy*dy)+float64(dz*dz)+softening)
		}
	}
	return sum
}

func main() {
	lib.Run(func(i int) uint32 {
		bodies := makeBodies(lib.NewRng(uint32(i)))
		hash := lib.NewHash()
		hash.AddFloat(energy(bodies))
		for range steps {
			advance(bodies)
		}
		hash.AddFloat(energy(bodies))
		for _, b := range bodies {
			hash.AddFloat(b.x)
			hash.AddFloat(b.y)
			hash.AddFloat(b.z)
		}
		return hash.Value()
	})
}
