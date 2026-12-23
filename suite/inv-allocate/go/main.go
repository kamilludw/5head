package main

import (
	"cmp"
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	campaignCount = 60
	// Impressions are allocated in blocks of this many.
	blockSize = 1000
)

var daypartStarts = []int{0, 6, 10, 16, 20}

// slot is a screen in one daypart, with the blocks a week holds.
type slot struct {
	screen   *lib.Screen
	daypart  int
	capacity int
}

type campaign struct {
	id             int
	goal           int
	countries      map[string]bool
	venuePenalties map[string]int // what a block on each targeted venue costs on top of the screen's own price
	dayparts       int            // bit d is set if daypart d is targeted
	category       int
}

type row struct {
	slot   *slot
	blocks int
}

type allocation struct {
	campaign  *campaign
	delivered int
	shortfall int
	cost      int
	rows      []row
}

type edge struct{ to, residual, cost int }

// flowNetwork stores edges in pairs: edge e^1 is the reverse of edge e and holds its flow.
type flowNetwork struct {
	edges      []edge
	adjacency  [][]int
	potentials []int
	levels     []int
	nextEdge   []int // per node, the first edge that the current blocking flow has not used up
}

func newFlowNetwork(nodes int) *flowNetwork {
	return &flowNetwork{adjacency: make([][]int, nodes), potentials: make([]int, nodes)}
}

func (n *flowNetwork) addEdge(from, to, capacity, cost int) int {
	id := len(n.edges)
	n.edges = append(n.edges, edge{to, capacity, cost}, edge{from, 0, -cost})
	n.adjacency[from] = append(n.adjacency[from], id)
	n.adjacency[to] = append(n.adjacency[to], id+1)
	return id
}

func (n *flowNetwork) flowOf(id int) int { return n.edges[id^1].residual }

// minCostMaxFlow sends as much as possible from source to sink, at the lowest cost for that amount.
// Costs must not be negative.
func (n *flowNetwork) minCostMaxFlow(source, sink int) (flow, cost int) {
	for n.raisePotentials(source, sink) {
		pushed := 0
		for n.assignLevels(source, sink) {
			n.nextEdge = make([]int, len(n.adjacency))
			pushed += n.push(source, sink, math.MaxInt)
		}
		flow += pushed
		cost += pushed * (n.potentials[sink] - n.potentials[source])
	}
	return flow, cost
}

func (n *flowNetwork) reducedCost(from int, e *edge) int {
	return e.cost + n.potentials[from] - n.potentials[e.to]
}

// raisePotentials makes the shortest paths to the sink free under reduced costs, and reports whether there are any.
func (n *flowNetwork) raisePotentials(source, sink int) bool {
	distances := make([]int, len(n.adjacency))
	for i := range distances {
		distances[i] = math.MaxInt
	}
	distances[source] = 0
	buckets := [][]int{{source}}
	for distance := 0; distance < len(buckets) && distance < distances[sink]; distance++ {
		// The bucket grows during the loop when an edge is free.
		for i := 0; i < len(buckets[distance]); i++ {
			node := buckets[distance][i]
			if distances[node] != distance {
				continue
			}
			for _, id := range n.adjacency[node] {
				e := &n.edges[id]
				if e.residual == 0 {
					continue
				}
				next := distance + n.reducedCost(node, e)
				if next >= distances[e.to] {
					continue
				}
				distances[e.to] = next
				for len(buckets) <= next {
					buckets = append(buckets, nil)
				}
				buckets[next] = append(buckets[next], e.to)
			}
		}
	}
	limit := distances[sink]
	if limit == math.MaxInt {
		return false
	}
	for node, distance := range distances {
		n.potentials[node] += min(distance, limit)
	}
	return true
}

// assignLevels numbers the nodes by steps from the source over free edges, and reports whether any lead to the sink.
func (n *flowNetwork) assignLevels(source, sink int) bool {
	n.levels = make([]int, len(n.adjacency))
	for i := range n.levels {
		n.levels[i] = -1
	}
	n.levels[source] = 0
	queue := []int{source}
	for i := 0; i < len(queue); i++ {
		node := queue[i]
		for _, id := range n.adjacency[node] {
			e := &n.edges[id]
			if e.residual == 0 || n.levels[e.to] != -1 || n.reducedCost(node, e) != 0 {
				continue
			}
			n.levels[e.to] = n.levels[node] + 1
			queue = append(queue, e.to)
		}
	}
	return n.levels[sink] != -1
}

// push sends up to limit from node to the sink along free edges, one level at a time.
func (n *flowNetwork) push(node, sink, limit int) int {
	if node == sink {
		return limit
	}
	ids := n.adjacency[node]
	pushed := 0
	for ; n.nextEdge[node] < len(ids); n.nextEdge[node]++ {
		id := ids[n.nextEdge[node]]
		e := &n.edges[id]
		if e.residual == 0 || n.levels[e.to] != n.levels[node]+1 || n.reducedCost(node, e) != 0 {
			continue
		}
		amount := n.push(e.to, sink, min(limit-pushed, e.residual))
		e.residual -= amount
		n.edges[id^1].residual += amount
		pushed += amount
		if pushed == limit {
			break
		}
	}
	return pushed
}

func makeSlots(pool []lib.Screen) []slot {
	var slots []slot
	for i := range pool {
		impressions := make([]int, len(daypartStarts))
		daypart := 0
		for h, expected := range lib.HourlyImpressions(&pool[i]) {
			for d, start := range daypartStarts {
				if start <= h%24 {
					daypart = d
				}
			}
			impressions[daypart] += int(expected)
		}
		for daypart, total := range impressions {
			if capacity := total / blockSize; capacity > 0 {
				slots = append(slots, slot{&pool[i], daypart, capacity})
			}
		}
	}
	return slots
}

func drawCampaign(rng *lib.Rng, id int) campaign {
	c := campaign{id: id, goal: 100 + rng.Below(900), countries: map[string]bool{}, venuePenalties: map[string]int{}}
	for _, country := range lib.Countries {
		if rng.Below(4) == 0 {
			c.countries[country] = true
		}
	}
	for _, venue := range lib.Venues {
		if penalty := rng.Below(12); penalty < 8 {
			c.venuePenalties[venue] = penalty
		}
	}
	c.dayparts = 1 + rng.Below(31)
	c.category = rng.Below(24)
	return c
}

// blockCost returns the cost of a block of this slot, and whether the campaign targets it at all.
func (c *campaign) blockCost(s *slot) (cost int, ok bool) {
	if c.dayparts>>s.daypart&1 == 0 || s.screen.BlockedCategories>>c.category&1 == 1 {
		return 0, false
	}
	if !c.countries[s.screen.Country] {
		return 0, false
	}
	penalty, ok := c.venuePenalties[s.screen.Venue]
	return 1 + s.screen.FloorCents/200 + penalty, ok
}

type offer struct {
	slot       *slot
	cost, edge int
}

func allocate(campaigns []campaign, slots []slot, freeBlocks []int) (blocks, cost int, allocations []allocation) {
	const source, sink, firstCampaign = 0, 1, 2
	firstSlot := firstCampaign + len(campaigns)
	network := newFlowNetwork(firstSlot + len(slots))
	for s, free := range freeBlocks {
		network.addEdge(firstSlot+s, sink, free, 0)
	}
	offers := make([][]offer, len(campaigns))
	for i := range campaigns {
		c := &campaigns[i]
		network.addEdge(source, firstCampaign+i, c.goal, 0)
		for s := range slots {
			if cost, ok := c.blockCost(&slots[s]); ok {
				id := network.addEdge(firstCampaign+i, firstSlot+s, c.goal, cost)
				offers[i] = append(offers[i], offer{&slots[s], cost, id})
			}
		}
	}

	blocks, cost = network.minCostMaxFlow(source, sink)

	allocations = make([]allocation, len(campaigns))
	for i := range campaigns {
		a := allocation{campaign: &campaigns[i], shortfall: campaigns[i].goal}
		for _, o := range offers[i] {
			blocks := network.flowOf(o.edge)
			if blocks == 0 {
				continue
			}
			a.delivered += blocks
			a.shortfall -= blocks
			a.cost += blocks * o.cost
			a.rows = append(a.rows, row{o.slot, blocks})
		}
		slices.SortFunc(a.rows, func(a, b row) int {
			return cmp.Or(
				cmp.Compare(b.blocks, a.blocks),
				cmp.Compare(a.slot.screen.ID, b.slot.screen.ID),
				cmp.Compare(a.slot.daypart, b.slot.daypart),
			)
		})
		allocations[i] = a
	}
	slices.SortFunc(allocations, func(a, b allocation) int {
		return cmp.Or(cmp.Compare(b.shortfall, a.shortfall), cmp.Compare(a.campaign.id, b.campaign.id))
	})
	return blocks, cost, allocations
}

func main() {
	slots := makeSlots(lib.MakePool(600, 4))

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		freeBlocks := make([]int, len(slots))
		for s, slot := range slots {
			freeBlocks[s] = slot.capacity - slot.capacity*rng.Below(60)/100
		}
		campaigns := make([]campaign, campaignCount)
		for c := range campaigns {
			campaigns[c] = drawCampaign(rng, c+1)
		}
		blocks, cost, allocations := allocate(campaigns, slots, freeBlocks)

		hash := lib.NewHash()
		hash.AddInt(blocks)
		hash.AddInt(cost)
		for _, a := range allocations {
			hash.AddInt(a.campaign.id)
			hash.AddInt(a.delivered)
			hash.AddInt(a.shortfall)
			screens := map[int]bool{}
			for _, r := range a.rows {
				screens[r.slot.screen.ID] = true
			}
			hash.AddInt(len(screens))
			averageCost := 0.0
			if a.delivered > 0 {
				averageCost = float64(a.cost) / float64(a.delivered)
			}
			hash.AddFloat(averageCost)
			for _, r := range a.rows {
				hash.AddInt(r.slot.screen.ID)
				hash.AddInt(r.slot.daypart)
				hash.AddInt(r.blocks)
			}
		}
		return hash.Value()
	})
}
