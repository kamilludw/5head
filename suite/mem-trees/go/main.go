package main

import lib "fivehead/lib/go"

const (
	largeDepth   = 22
	descents     = 20
	descentSteps = 8
)

// batches have about the same number of nodes each.
var batches = []struct{ depth, trees int }{{4, 16_000}, {8, 1240}, {12, 100}, {16, 8}}

type node struct {
	value       int
	left, right *node
}

func grow(rng *lib.Rng, depth int) *node {
	n := &node{value: rng.Below(1_000_000)}
	n.left = growChild(rng, depth)
	n.right = growChild(rng, depth)
	return n
}

func growChild(rng *lib.Rng, parentDepth int) *node {
	if parentDepth == 0 || rng.Below(16) == 0 {
		return nil
	}
	return grow(rng, parentDepth-1)
}

func (n *node) count() int {
	if n == nil {
		return 0
	}
	return 1 + n.left.count() + n.right.count()
}

// mix depends on every value and on the shape.
func (n *node) mix() uint32 {
	if n == nil {
		return 1
	}
	return uint32(n.value) + 31*n.left.mix() + 17*n.right.mix()
}

func (n *node) descend(rng *lib.Rng) *node {
	for range descentSteps {
		child := n.left
		if rng.Below(2) == 1 {
			child = n.right
		}
		if child == nil {
			break
		}
		n = child
	}
	return n
}

func main() {
	large := grow(lib.NewRng(1), largeDepth)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 10))
		hash := lib.NewHash()
		for _, batch := range batches {
			for range batch.trees {
				tree := grow(rng, batch.depth)
				hash.AddInt(tree.count())
				hash.Add(tree.mix())
			}
		}
		for range descents {
			hash.Add(large.descend(rng).mix())
		}
		return hash.Value()
	})
}
