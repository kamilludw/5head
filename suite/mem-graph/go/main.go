package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	nodeCount    = 300_000
	rewires      = 40_000
	replacements = 4000
	searches     = 60
	searchLimit  = 1500
	walkSteps    = 50_000
)

type node struct {
	id, score  int
	neighbours []*node
	seenBy     int // the number of the last search that reached this node
}

// removeNeighbour moves the last neighbour into the gap.
func (n *node) removeNeighbour(neighbour *node) {
	at := slices.Index(n.neighbours, neighbour)
	last := len(n.neighbours) - 1
	n.neighbours[at] = n.neighbours[last]
	n.neighbours[last] = nil // so that the array does not keep the node alive
	n.neighbours = n.neighbours[:last]
}

type graph struct {
	nodes    []*node
	links    int
	nextID   int
	searches int
}

func newGraph(size int, rng *lib.Rng) *graph {
	g := &graph{nodes: make([]*node, size)}
	for i := range g.nodes {
		g.nodes[i] = g.createNode(rng)
	}
	for _, n := range g.nodes {
		g.linkRandomly(n, 4, rng)
	}
	return g
}

func (g *graph) randomNode(rng *lib.Rng) *node { return g.nodes[rng.Below(len(g.nodes))] }

func (g *graph) rewire(rng *lib.Rng) {
	n := g.randomNode(rng)
	if len(n.neighbours) == 0 {
		return
	}
	old := n.neighbours[rng.Below(len(n.neighbours))]
	target := g.randomNode(rng)
	g.unlink(n, old)
	g.link(n, target)
}

func (g *graph) replace(place int, rng *lib.Rng) {
	old := g.nodes[place]
	for _, neighbour := range old.neighbours {
		neighbour.removeNeighbour(old)
	}
	g.links -= len(old.neighbours)
	n := g.createNode(rng)
	g.nodes[place] = n
	g.linkRandomly(n, 8, rng)
}

// search goes breadth first and stops at limit nodes.
func (g *graph) search(start *node, limit int) []*node {
	g.searches++
	start.seenBy = g.searches
	found := []*node{start}
	for next := 0; next < len(found); next++ {
		for _, neighbour := range found[next].neighbours {
			if neighbour.seenBy == g.searches {
				continue
			}
			neighbour.seenBy = g.searches
			found = append(found, neighbour)
			if len(found) == limit {
				return found
			}
		}
	}
	return found
}

func (g *graph) createNode(rng *lib.Rng) *node {
	n := &node{id: g.nextID, score: rng.Below(1000)}
	g.nextID++
	return n
}

func (g *graph) linkRandomly(n *node, times int, rng *lib.Rng) {
	for range times {
		g.link(n, g.randomNode(rng))
	}
}

func (g *graph) link(a, b *node) {
	if a == b || slices.Contains(a.neighbours, b) {
		return
	}
	a.neighbours = append(a.neighbours, b)
	b.neighbours = append(b.neighbours, a)
	g.links++
}

func (g *graph) unlink(a, b *node) {
	a.removeNeighbour(b)
	b.removeNeighbour(a)
	g.links--
}

// findHub returns the node whose neighbours have the highest total score.
func findHub(nodes []*node) (hub *node, hubTotal int) {
	for _, n := range nodes {
		total := 0
		for _, neighbour := range n.neighbours {
			total += neighbour.score
		}
		if hub == nil || total > hubTotal || total == hubTotal && n.id < hub.id {
			hub, hubTotal = n, total
		}
	}
	return hub, hubTotal
}

func main() {
	g := newGraph(nodeCount, lib.NewRng(1))

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 10))
		hash := lib.NewHash()
		for range rewires {
			g.rewire(rng)
		}
		for range replacements {
			g.replace(rng.Below(nodeCount), rng)
		}
		for range searches {
			found := g.search(g.randomNode(rng), searchLimit)
			hub, total := findHub(found)
			hash.AddInt(len(found))
			hash.AddInt(found[len(found)-1].id)
			hash.AddInt(hub.id)
			hash.AddInt(total)
		}
		n := g.randomNode(rng)
		for range walkSteps {
			if len(n.neighbours) == 0 {
				n = g.randomNode(rng)
			} else {
				n = n.neighbours[rng.Below(len(n.neighbours))]
			}
			hash.AddInt(n.id)
		}
		hash.AddInt(g.links)
		hash.AddInt(g.nextID)
		return hash.Value()
	})
}
