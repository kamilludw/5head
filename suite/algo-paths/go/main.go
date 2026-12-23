package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	side      = 200
	junctions = side * side
	spacing   = 250
	mainEvery = 20
	mainPace  = 2

	depots       = 3
	destinations = 50
	pairs        = 24

	unreached = math.MaxInt32
)

type road struct{ from, to, cost int32 }

// network has the roads that leave junction n in firstRoad[n] up to firstRoad[n+1].
type network struct {
	x, y      []int32
	firstRoad []int32
	ends      []int32
	costs     []int32
}

// tree holds the cheapest ways from one junction to all others.
type tree struct {
	source   int32
	costs    []int32
	previous []int32
}

type route struct {
	cost    int32
	settled int
	path    []int32
}

func drawRoads(rng *lib.Rng, x, y []int32) []road {
	var roads []road
	connect := func(a, b, missing int, isMain bool) {
		fate, pace := missing, mainPace
		if !isMain {
			if fate = rng.Below(20); fate < missing {
				return
			}
			pace = 3 + rng.Below(4)
		}
		cost := int32(math.Ceil(distanceBetween(x[a]-x[b], y[a]-y[b]))) * int32(pace)
		if fate != 19 {
			roads = append(roads, road{int32(a), int32(b), cost})
		}
		if fate != 18 {
			roads = append(roads, road{int32(b), int32(a), cost})
		}
	}
	for row := range side {
		for column := range side {
			node := row*side + column
			hasRight := column+1 < side
			hasLower := row+1 < side
			if hasRight {
				connect(node, node+1, 3, row%mainEvery == 0)
			}
			if hasLower {
				connect(node, node+side, 3, column%mainEvery == 0)
			}
			if hasRight && hasLower {
				connect(node, node+side+1, 17, false)
			}
		}
	}
	return roads
}

func distanceBetween(dx, dy int32) float64 {
	x, y := float64(dx), float64(dy)
	return math.Sqrt(float64(x*x) + float64(y*y))
}

func newNetwork() *network {
	rng := lib.NewRng(1)
	x := make([]int32, junctions)
	y := make([]int32, junctions)
	for node := range junctions {
		x[node] = int32(spacing*(node%side) + rng.Below(151))
		y[node] = int32(spacing*(node/side) + rng.Below(151))
	}
	roads := drawRoads(rng, x, y)

	firstRoad := make([]int32, junctions+1)
	for _, r := range roads {
		firstRoad[r.from+1]++
	}
	for node := range junctions {
		firstRoad[node+1] += firstRoad[node]
	}
	next := slices.Clone(firstRoad)
	ends := make([]int32, len(roads))
	costs := make([]int32, len(roads))
	for _, r := range roads {
		slot := next[r.from]
		next[r.from]++
		ends[slot] = r.to
		costs[slot] = r.cost
	}
	return &network{x, y, firstRoad, ends, costs}
}

type entry struct{ priority, node int32 }

func (e entry) isBefore(other entry) bool {
	return e.priority < other.priority || e.priority == other.priority && e.node < other.node
}

// queue is a binary heap with the lowest entry on top.
type queue struct{ items []entry }

func (q *queue) push(item entry) {
	i := len(q.items)
	q.items = append(q.items, item)
	for i > 0 {
		parent := (i - 1) / 2
		if !item.isBefore(q.items[parent]) {
			break
		}
		q.items[i] = q.items[parent]
		i = parent
	}
	q.items[i] = item
}

func (q *queue) pop() (top entry, ok bool) {
	if len(q.items) == 0 {
		return entry{}, false
	}
	top = q.items[0]
	last := q.items[len(q.items)-1]
	q.items = q.items[:len(q.items)-1]
	if len(q.items) > 0 {
		q.siftDown(last)
	}
	return top, true
}

// siftDown puts item in the place of the top and lets it sink.
func (q *queue) siftDown(item entry) {
	items := q.items
	i := 0
	for {
		child := 2*i + 1
		if child >= len(items) {
			break
		}
		if child+1 < len(items) && items[child+1].isBefore(items[child]) {
			child++
		}
		if !items[child].isBefore(item) {
			break
		}
		items[i] = items[child]
		i = child
	}
	items[i] = item
}

func newTree(source int32) *tree {
	t := &tree{source, make([]int32, junctions), make([]int32, junctions)}
	for node := range t.costs {
		t.costs[node] = unreached
	}
	t.costs[source] = 0
	return t
}

func (n *network) dijkstra(source int32) *tree {
	t := newTree(source)
	var q queue
	q.push(entry{0, source})
	for e, ok := q.pop(); ok; e, ok = q.pop() {
		cost, node := e.priority, e.node
		if cost > t.costs[node] {
			continue
		}
		for r := n.firstRoad[node]; r < n.firstRoad[node+1]; r++ {
			end := n.ends[r]
			through := cost + n.costs[r]
			if through >= t.costs[end] {
				continue
			}
			t.costs[end] = through
			t.previous[end] = node
			q.push(entry{through, end})
		}
	}
	return t
}

func (n *network) aStar(source, target int32) route {
	t := newTree(source)
	isSettled := make([]bool, junctions)
	bound := func(node int32) int32 {
		return mainPace * int32(math.Floor(distanceBetween(n.x[node]-n.x[target], n.y[node]-n.y[target])))
	}
	settled := 0
	var q queue
	q.push(entry{bound(source), source})
	for e, ok := q.pop(); ok; e, ok = q.pop() {
		node := e.node
		if isSettled[node] {
			continue
		}
		isSettled[node] = true
		settled++
		if node == target {
			break
		}
		for r := n.firstRoad[node]; r < n.firstRoad[node+1]; r++ {
			end := n.ends[r]
			through := t.costs[node] + n.costs[r]
			if through >= t.costs[end] {
				continue
			}
			t.costs[end] = through
			t.previous[end] = node
			q.push(entry{through + bound(end), end})
		}
	}
	return route{t.costs[target], settled, t.pathTo(target)}
}

// pathTo returns the way from the source to the target, both included; empty if there is none.
func (t *tree) pathTo(target int32) []int32 {
	if t.costs[target] == unreached {
		return nil
	}
	path := []int32{target}
	for node := target; node != t.source; {
		node = t.previous[node]
		path = append(path, node)
	}
	slices.Reverse(path)
	return path
}

func hashPath(hash *lib.Hash, path []int32) {
	hash.AddInt(len(path))
	for _, node := range path {
		hash.Add(uint32(node))
	}
}

func main() {
	n := newNetwork()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range depots {
			t := n.dijkstra(int32(rng.Below(junctions)))
			for _, cost := range t.costs {
				hash.Add(uint32(cost))
			}
			for range destinations {
				hashPath(hash, t.pathTo(int32(rng.Below(junctions))))
			}
		}
		for range pairs {
			source := int32(rng.Below(junctions))
			r := n.aStar(source, int32(rng.Below(junctions)))
			hash.Add(uint32(r.cost))
			hash.AddInt(r.settled)
			hashPath(hash, r.path)
		}
		return hash.Value()
	})
}
