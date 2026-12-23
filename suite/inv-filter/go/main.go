package main

import (
	"cmp"
	"maps"
	"slices"

	lib "fivehead/lib/go"
)

type query struct {
	country, venueA, venueB string
	category                int
	maxFloor                int
	minImpressions          int
	tag                     string
	portrait                bool
	page                    int
}

func drawQuery(rng *lib.Rng) query {
	return query{
		country:        lib.Countries[rng.Below(12)],
		venueA:         lib.Venues[rng.Below(16)],
		venueB:         lib.Venues[rng.Below(16)],
		category:       rng.Below(24),
		maxFloor:       500 + rng.Below(1500),
		minImpressions: rng.Below(100_000),
		tag:            lib.Tags[rng.Below(32)],
		portrait:       rng.Below(2) == 1,
		page:           rng.Below(5),
	}
}

func (q *query) matches(s *lib.Screen) bool {
	return s.Country != q.country &&
		s.Venue != q.venueA &&
		s.Venue != q.venueB &&
		s.BlockedCategories>>q.category&1 == 0 &&
		s.FloorCents <= q.maxFloor &&
		s.WeeklyImpressions >= q.minImpressions &&
		!slices.Contains(s.Tags, q.tag) &&
		(!q.portrait || s.Height > s.Width)
}

func hashFacet(hash *lib.Hash, facet map[string]int) {
	for _, key := range slices.Sorted(maps.Keys(facet)) {
		hash.AddString(key)
		hash.AddInt(facet[key])
	}
}

func main() {
	pool := lib.MakePool(50_000, 1)

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range 10 {
			q := drawQuery(rng)
			var found []*lib.Screen
			for j := range pool {
				if q.matches(&pool[j]) {
					found = append(found, &pool[j])
				}
			}
			countries, venues, cities := map[string]int{}, map[string]int{}, map[string]int{}
			for _, s := range found {
				countries[s.Country]++
				venues[s.Venue]++
				cities[s.City]++
			}
			slices.SortFunc(found, func(a, b *lib.Screen) int {
				return cmp.Or(cmp.Compare(b.WeeklyImpressions, a.WeeklyImpressions), cmp.Compare(a.ID, b.ID))
			})

			hash.AddInt(len(found))
			for _, facet := range []map[string]int{countries, venues, cities} {
				hashFacet(hash, facet)
			}
			from := min(q.page*50, len(found))
			for _, s := range found[from:min(from+50, len(found))] {
				hash.AddInt(s.ID)
			}
		}
		return hash.Value()
	})
}
