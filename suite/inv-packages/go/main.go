package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	segmentsPerCity = 20
	segmentCount    = lib.CityCount * segmentsPerCity
)

// offer is what a package can be built from: a screen, its weekly price and the segments it reaches.
type offer struct {
	screen    *lib.Screen
	costCents int
	segments  []int
}

type brief struct {
	budgetCents   int
	maxPerCity    int
	category      int
	excludedVenue string
	segmentValues []int // what reaching each segment is worth to this advertiser
}

type pack struct {
	screenIDs       []int
	costCents       int
	value           int
	segmentsCovered int
	evaluations     int
}

// candidate's value was right when round screens had been chosen, and can only have fallen since.
type candidate struct {
	offer *offer
	value int
	round int
}

func (c candidate) betterThan(other candidate) bool {
	left := c.value * other.offer.costCents
	right := other.value * c.offer.costCents
	if left != right {
		return left > right
	}
	return c.offer.screen.ID < other.offer.screen.ID
}

// candidateHeap is a binary heap with the best candidate on top.
type candidateHeap struct{ items []candidate }

func newCandidateHeap(items []candidate) *candidateHeap {
	h := &candidateHeap{items}
	for i := len(items)/2 - 1; i >= 0; i-- {
		h.siftDown(i)
	}
	return h
}

func (h *candidateHeap) push(item candidate) {
	i := len(h.items)
	h.items = append(h.items, item)
	for i > 0 {
		parent := (i - 1) / 2
		if !item.betterThan(h.items[parent]) {
			break
		}
		h.items[i] = h.items[parent]
		i = parent
	}
	h.items[i] = item
}

func (h *candidateHeap) pop() (top candidate, ok bool) {
	if len(h.items) == 0 {
		return candidate{}, false
	}
	top = h.items[0]
	last := len(h.items) - 1
	h.items[0] = h.items[last]
	h.items = h.items[:last]
	if last > 0 {
		h.siftDown(0)
	}
	return top, true
}

func (h *candidateHeap) siftDown(i int) {
	item := h.items[i]
	for {
		child := 2*i + 1
		if child >= len(h.items) {
			break
		}
		if child+1 < len(h.items) && h.items[child+1].betterThan(h.items[child]) {
			child++
		}
		if !h.items[child].betterThan(item) {
			break
		}
		h.items[i] = h.items[child]
		i = child
	}
	h.items[i] = item
}

func makeOffers(pool []lib.Screen) []offer {
	cities := map[string]int{}
	offers := make([]offer, len(pool))
	for i := range pool {
		s := &pool[i]
		city, ok := cities[s.City]
		if !ok {
			city = len(cities)
			cities[s.City] = city
		}
		rng := lib.NewRng(uint32(s.ID))
		var segments []int
		for range 12 {
			segments = append(segments, city*segmentsPerCity+rng.Below(segmentsPerCity))
		}
		for range 24 + rng.Below(24) {
			u := rng.Float()
			segments = append(segments, int(u*u*segmentCount))
		}
		slices.Sort(segments)
		offers[i] = offer{
			screen:    s,
			costCents: 1 + s.FloorCents*s.WeeklyImpressions/1000,
			segments:  slices.Compact(segments),
		}
	}
	return offers
}

func drawBrief(rng *lib.Rng, people []int) brief {
	b := brief{
		budgetCents:   (5 + rng.Below(60)) * 5_000,
		maxPerCity:    2 + rng.Below(8),
		category:      rng.Below(24),
		excludedVenue: lib.Venues[rng.Below(16)],
		segmentValues: make([]int, len(people)),
	}
	for i, n := range people {
		b.segmentValues[i] = n * rng.Below(4)
	}
	return b
}

func (o *offer) value(segmentValues []int) int {
	value := 0
	for _, segment := range o.segments {
		value += segmentValues[segment]
	}
	return value
}

func buildPackage(b *brief, offers []offer) pack {
	uncovered := slices.Clone(b.segmentValues)
	var candidates []candidate
	for i := range offers {
		o := &offers[i]
		if o.screen.BlockedCategories>>b.category&1 == 0 && o.screen.Venue != b.excludedVenue {
			candidates = append(candidates, candidate{offer: o, value: o.value(uncovered)})
		}
	}
	heap := newCandidateHeap(candidates)
	chosenPerCity := map[string]int{}
	var result pack

	for best, ok := heap.pop(); ok; best, ok = heap.pop() {
		o := best.offer
		if result.costCents+o.costCents > b.budgetCents || chosenPerCity[o.screen.City] >= b.maxPerCity {
			continue
		}
		if best.round < len(result.screenIDs) {
			fresh := o.value(uncovered)
			result.evaluations++
			if fresh > 0 {
				heap.push(candidate{offer: o, value: fresh, round: len(result.screenIDs)})
			}
			continue
		}
		result.screenIDs = append(result.screenIDs, o.screen.ID)
		result.costCents += o.costCents
		result.value += best.value
		chosenPerCity[o.screen.City]++
		for _, segment := range o.segments {
			if uncovered[segment] > 0 {
				result.segmentsCovered++
			}
			uncovered[segment] = 0
		}
	}
	return result
}

func main() {
	offers := makeOffers(lib.MakePool(5_000, 3))
	peopleRng := lib.NewRng(3)
	people := make([]int, segmentCount)
	for i := range people {
		people[i] = 200 + peopleRng.Below(5000)
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range 24 {
			b := drawBrief(rng, people)
			result := buildPackage(&b, offers)
			for _, id := range result.screenIDs {
				hash.AddInt(id)
			}
			hash.AddInt(result.costCents)
			hash.AddInt(result.value)
			hash.AddInt(result.segmentsCovered)
			hash.AddInt(result.evaluations)
		}
		return hash.Value()
	})
}
