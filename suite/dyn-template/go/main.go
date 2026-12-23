package main

import (
	"fmt"
	"log"

	lib "fivehead/lib/go"
)

const now = 1_798_000_000

var (
	brands   = []string{`Café "Noir"`, "Ben & Søn's", "Fish <&> Chips", "Smørrebrød Hús", "Brød & Co", "L'Été"}
	weathers = []string{"sunny", "cloudy", "rain", "snow", "fog"}
	alerts   = []string{"", "", "Wind > 90 km/h", "Black ice: don't drive", "Heat & smog"}
	places   = []string{"Århus", "Köln", "Málaga", "Bath & Wells", "King's Lynn", "Tromsø", "Oslo S", "Paris-Est", "Gent"}
	dishes   = []string{"Flat white", "Mac & cheese", "Crème brûlée", "Shepherd's pie", `Soup "du jour"`, "Rösti", "Bao <spicy>"}
	labels   = []string{"vegan", "gluten-free", "new!", "< 500 kcal"}
	products = []string{"Umbrella", `Earbuds "Pro"`, "Rain coat", "Men's boots", "Sun cream 50+", "Thermos & cup"}
	teams    = []string{"Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"}
)

func pick(rng *lib.Rng, from []string) string {
	return from[rng.Below(len(from))]
}

// list returns least to least+extra items.
func list(rng *lib.Rng, least, extra int, item func() any) []any {
	items := make([]any, least+rng.Below(extra+1))
	for i := range items {
		items[i] = item()
	}
	return items
}

func makeFeed(rng *lib.Rng) any {
	return map[string]any{
		"brand": pick(rng, brands),
		"now":   now + rng.Below(86_400),
		"weather": map[string]any{
			"kind":  pick(rng, weathers),
			"high":  rng.Below(35) - 5,
			"alert": pick(rng, alerts),
			"days": list(rng, 5, 5, func() any {
				return map[string]any{
					"at":   now + rng.Below(10)*86_400,
					"kind": pick(rng, weathers),
					"high": rng.Below(35) - 5,
					"low":  rng.Below(20) - 15,
					"rain": rng.Below(3) * rng.Below(20),
				}
			}),
		},
		"departures": list(rng, 6, 6, func() any {
			return map[string]any{
				"at":       now + rng.Below(7200),
				"line":     fmt.Sprintf("%s %d", pick(rng, []string{"IC", "RE", "S"}), 1+rng.Below(99)),
				"to":       pick(rng, places),
				"via":      list(rng, 0, 3, func() any { return pick(rng, places) }),
				"platform": 1 + rng.Below(24),
				"delay":    oneIn(rng, 3, func() int { return rng.Below(40) }),
			}
		}),
		"menu": list(rng, 2, 1, func() any {
			return map[string]any{
				"title": pick(rng, []string{"Déjeuner", "Drinks", "Sweet & small"}),
				"dishes": list(rng, 4, 4, func() any {
					return map[string]any{
						"name":   pick(rng, dishes),
						"price":  250 + rng.Below(2500),
						"hot":    rng.Below(4) == 0,
						"labels": list(rng, 0, 2, func() any { return pick(rng, labels) }),
					}
				}),
			}
		}),
		"offers": list(rng, 4, 5, func() any {
			return map[string]any{
				"sku":   rng.Below(1_000_000),
				"name":  pick(rng, products),
				"price": 99 + rng.Below(150_000),
				"was":   rng.Below(2) * (150_000 + rng.Below(100_000)),
				"left":  oneIn(rng, 3, func() int { return 1 + rng.Below(9) }),
				"ends":  now + rng.Below(1_000_000),
			}
		}),
		"fixtures": list(rng, 6, 6, func() any {
			return map[string]any{
				"home":    pick(rng, teams),
				"away":    pick(rng, teams),
				"at":      now + rng.Below(86_400),
				"live":    rng.Below(3) == 0,
				"goals":   rng.Below(5),
				"against": rng.Below(5),
				"minute":  1 + rng.Below(90),
				"stake":   rng.Below(2_000_000),
			}
		}),
	}
}

// oneIn returns 0 except one time in n.
func oneIn(rng *lib.Rng, n int, value func() int) int {
	if rng.Below(n) != 0 {
		return 0
	}
	return value()
}

func screenScope(s *lib.Screen) any {
	tags := make([]any, len(s.Tags))
	for i, tag := range s.Tags {
		tags[i] = tag
	}
	return map[string]any{
		"screen": map[string]any{
			"code":     s.Code,
			"name":     s.Name,
			"city":     s.City,
			"venue":    s.Venue,
			"width":    s.Width,
			"height":   s.Height,
			"portrait": s.Height > s.Width,
			"tags":     tags,
		},
	}
}

func main() {
	pool := lib.MakePool(5000, 1)

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		parsed := make([][]node, len(templates))
		for t, source := range templates {
			nodes, err := parse(source)
			if err != nil {
				log.Fatal(err)
			}
			parsed[t] = nodes
		}
		feeds := map[string]any{}
		for _, country := range lib.Countries {
			feeds[country] = makeFeed(rng)
		}
		for n := range 4000 {
			screen := &pool[rng.Below(len(pool))]
			html := render(parsed[n%len(parsed)], feeds[screen.Country], screenScope(screen))
			if i%8 == 7 {
				hash.AddBytes([]byte(html))
			} else {
				hash.AddInt(len(html))
			}
		}
		return hash.Value()
	})
}
