package main

import (
	"encoding/json/v2"
	"log"

	lib "fivehead/lib/go"
)

const start = 1_798_020_000

var (
	codes    = []string{"clear", "fair", "partly", "overcast", "drizzle", "showers", "sleet", "snow", "mist", "haze"}
	teams    = []string{"Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"}
	statuses = []string{"live", "live", "scheduled", "scheduled", "scheduled", "final", "postponed", "suspended"}
	skus     = []string{"umbrella", "lemonade", "scarf", "flat-white", "poncho", "sun-cream", "gloves", "iced-tea", "boots", "cap", "muffin", "thermos"}
)

func takenAt(s int) int { return start + s*10_800 }

func makeSnapshot(s int, cities []string) snapshot {
	rng := lib.NewRng(uint32(100 + s))
	now := takenAt(s)
	var weather rawWeather
	for range 2 {
		for _, city := range cities {
			weather.Observations = append(weather.Observations, rawObservation{
				City:     city,
				At:       now - rng.Below(3600),
				Code:     codes[rng.Below(10)],
				TempDeci: makeTemperature(rng),
			})
		}
	}
	var fixtures rawFixtures
	for id := range 200 {
		fixtures.Matches = append(fixtures.Matches, rawMatch{
			ID:        id,
			Country:   lib.Countries[rng.Below(12)],
			Home:      teams[rng.Below(8)],
			Away:      teams[rng.Below(8)],
			Kickoff:   now - 7200 + rng.Below(43_200),
			Status:    statuses[rng.Below(8)],
			Score:     makeScore(rng),
			UpdatedAt: now - rng.Below(900),
		})
	}
	var stock rawStock
	for _, city := range cities {
		stock.Stores = append(stock.Stores, makeStore(rng, city, now))
	}
	for c := 0; c < len(cities); c += 10 {
		stock.Stores = append(stock.Stores, makeStore(rng, cities[c], now))
	}
	var prices rawPrices
	for _, country := range lib.Countries {
		for _, sku := range skus {
			p := rawPrice{Country: country, Sku: sku, Cents: rng.Below(3000) - 50}
			if rng.Below(2) == 0 {
				p.ListCents = new(1500 + rng.Below(2500))
			}
			p.ValidUntil = now - 600 + rng.Below(20_000)
			prices.Prices = append(prices.Prices, p)
		}
	}
	texts := [][]byte{marshal(weather), marshal(fixtures), marshal(stock), marshal(prices)}
	if s < 4 {
		texts[s] = texts[s][:len(texts[s])-2]
	}
	return snapshot{texts[0], texts[1], texts[2], texts[3]}
}

func makeTemperature(rng *lib.Rng) *int {
	switch rng.Below(20) {
	case 0:
		return nil
	case 1:
		return new(9999)
	default:
		return new(rng.Below(480) - 120)
	}
}

func makeScore(rng *lib.Rng) *score {
	if rng.Below(4) == 0 {
		return nil
	}
	return &score{Home: rng.Below(5), Away: rng.Below(5)}
}

func makeStore(rng *lib.Rng, city string, now int) rawStore {
	store := rawStore{City: city, UpdatedAt: now - rng.Below(4500)}
	for _, sku := range skus {
		level := rawLevel{Sku: sku, Qty: rng.Below(40) - 2}
		if rng.Below(3) == 0 {
			level.Reserved = new(rng.Below(8))
		}
		store.Levels = append(store.Levels, level)
	}
	return store
}

func citiesOf(pool []lib.Screen) []string {
	var cities []string
	seen := map[string]bool{}
	for i := range pool {
		if city := pool[i].City; !seen[city] {
			seen[city] = true
			cities = append(cities, city)
		}
	}
	return cities
}

type document struct {
	Now       int         `json:"now"`
	Feeds     []feedState `json:"feeds"`
	Decisions []decision  `json:"decisions"`
}

type feedState struct {
	Name     string `json:"name"`
	Status   string `json:"status"`
	Kept     int    `json:"kept"`
	Rejected int    `json:"rejected"`
}

func (f *feed[T]) state(name string) feedState {
	return feedState{name, f.status, f.kept, f.rejected}
}

func marshal(v any) []byte {
	text, err := json.Marshal(v)
	if err != nil {
		log.Fatal(err)
	}
	return text
}

func main() {
	pool := lib.MakePool(25_000, 1)
	cities := citiesOf(pool)
	var snapshots [7]snapshot
	for s := range snapshots {
		snapshots[s] = makeSnapshot(s, cities)
	}

	lib.Run(func(i int) uint32 {
		now := takenAt(i%7) + lib.NewRng(uint32(i)).Below(1800)
		f := loadFeeds(snapshots[i%7])
		doc := document{
			Now:       now,
			Feeds:     []feedState{f.weather.state("weather"), f.fixtures.state("fixtures"), f.stock.state("stock"), f.prices.state("prices")},
			Decisions: make([]decision, len(pool)),
		}
		for n := range pool {
			doc.Decisions[n] = decide(&pool[n], &campaigns[(pool[n].ID+i)%4], &f, now)
		}

		hash := lib.NewHash()
		text := marshal(doc)
		if i%8 == 7 {
			hash.AddBytes(text)
		} else {
			hash.AddInt(len(text))
		}
		return hash.Value()
	})
}
