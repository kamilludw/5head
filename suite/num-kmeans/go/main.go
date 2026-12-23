package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	dimensions   = 8
	pointCount   = 60_000
	centreCount  = 24
	clusterCount = 16
	steps        = 10
)

// at returns the coordinates of point n. Centroids are stored in the same way.
func at(points []float64, n int) []float64 {
	return points[n*dimensions : (n+1)*dimensions]
}

func makePoints() []float64 {
	rng := lib.NewRng(1)
	centres := make([]float64, centreCount*dimensions)
	for n := range centres {
		centres[n] = float64(rng.Float() * 10)
	}
	points := make([]float64, pointCount*dimensions)
	for p := range pointCount {
		centre := at(centres, rng.Below(centreCount))
		point := at(points, p)
		for d := range point {
			noise := float64((rng.Float() + rng.Float() + rng.Float() - 1.5) * 2)
			point[d] = centre[d] + noise
		}
	}
	return points
}

func chooseStart(rng *lib.Rng, points []float64) []float64 {
	var chosen []int
	for len(chosen) < clusterCount {
		p := rng.Below(pointCount)
		if !slices.Contains(chosen, p) {
			chosen = append(chosen, p)
		}
	}
	centroids := make([]float64, 0, clusterCount*dimensions)
	for _, p := range chosen {
		centroids = append(centroids, at(points, p)...)
	}
	return centroids
}

func squaredDistance(a, b []float64) float64 {
	sum := 0.0
	for d := range a {
		delta := a[d] - b[d]
		sum += float64(delta * delta)
	}
	return sum
}

// assign updates the cluster of every point.
func assign(points, centroids []float64, clusters []int32) (total float64, changes int) {
	for p := range clusters {
		point := at(points, p)
		nearest := int32(0)
		least := math.Inf(1)
		for c := range clusterCount {
			distance := squaredDistance(point, at(centroids, c))
			if distance < least {
				least = distance
				nearest = int32(c)
			}
		}
		total += least
		if clusters[p] != nearest {
			clusters[p] = nearest
			changes++
		}
	}
	return total, changes
}

// moveCentroids returns the number of points in each cluster.
func moveCentroids(points []float64, clusters []int32, centroids []float64) []int {
	sums := make([]float64, clusterCount*dimensions)
	counts := make([]int, clusterCount)
	for p, c := range clusters {
		counts[c]++
		sum := at(sums, int(c))
		for d, x := range at(points, p) {
			sum[d] += x
		}
	}
	for c, count := range counts {
		if count == 0 {
			continue
		}
		centroid := at(centroids, c)
		for d, sum := range at(sums, c) {
			centroid[d] = sum / float64(count)
		}
	}
	return counts
}

func main() {
	points := makePoints()

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		centroids := chooseStart(lib.NewRng(uint32(i)), points)
		clusters := make([]int32, pointCount)
		var counts []int
		for range steps {
			total, changes := assign(points, centroids, clusters)
			counts = moveCentroids(points, clusters, centroids)
			hash.AddFloat(total)
			hash.AddInt(changes)
		}
		for _, x := range centroids {
			hash.AddFloat(x)
		}
		for _, count := range counts {
			hash.AddInt(count)
		}
		for _, c := range clusters {
			hash.Add(uint32(c))
		}
		return hash.Value()
	})
}
