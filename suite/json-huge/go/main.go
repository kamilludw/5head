package main

import (
	"encoding/json/v2"
	"fmt"
	"log"
	"math"
	"slices"
	"strconv"

	lib "fivehead/lib/go"
)

const sitesPerNetwork = 160

var (
	networks = []string{"Nordlicht Außenwerbung", "Café Média", `Gebrüder "Groß" & Söhne`, "Österreich Plakat", "Señal Urbana", "Tromsø Skjerm", "Big Screen 🎬 Co", "Škoda & Čapek"}
	labels   = []string{"Foyer – north", "Główne wejście", `Lift "B"`, "Quai n° 4", "Food court ☕", "Übergang Süd", "Rolltreppe ↑", "Kassen 1/2"}
	notes    = []string{"Ring \"Haus C\",\nthen ask for Zoë.", `Path: C:\signage\player`, "Ladder needed\t(3 m)", "Clé à la réception", "Gate closes at 18:00", "Пропуск нужен"}
)

func pick(rng *lib.Rng, from []string) string { return from[rng.Below(len(from))] }

func makeCatalogue(pool []lib.Screen) catalogue {
	rng := lib.NewRng(2)
	c := catalogue{Owner: `Überblick "Alles" \ Tout`, GeneratedAt: 1_798_000_000}
	for screens := range slices.Chunk(pool, sitesPerNetwork) {
		id := len(c.Networks) + 1
		n := network{ID: id, Name: fmt.Sprintf("%s %d", pick(rng, networks), id)}
		n.Contact.Email = fmt.Sprintf("sales%d@example.com", id)
		if rng.Below(3) != 0 {
			n.Contact.Phone = new(fmt.Sprintf("+00 %d", 100_000+rng.Below(900_000)))
		}
		for i := range screens {
			n.Sites = append(n.Sites, makeSite(rng, &screens[i]))
		}
		c.Networks = append(c.Networks, n)
	}
	return c
}

func makeSite(rng *lib.Rng, screen *lib.Screen) site {
	s := site{
		Ref:      fmt.Sprintf("SITE-%d", screen.ID),
		Address:  address{Street: screen.Name, City: screen.City, Country: screen.Country},
		Venue:    screen.Venue,
		Position: [2]int{int(math.Floor(screen.Lat * 1_000_000)), int(math.Floor(screen.Lon * 1_000_000))},
	}
	if rng.Below(4) != 0 {
		s.Address.Zip = new(strconv.Itoa(10_000 + rng.Below(90_000)))
	}
	if rng.Below(3) == 0 {
		s.Notes = new(pick(rng, notes))
	}
	s.Panels = make([]panel, 1+rng.Below(3))
	for i := range s.Panels {
		s.Panels[i] = makePanel(rng, screen, i+1)
	}
	return s
}

func makePanel(rng *lib.Rng, screen *lib.Screen, number int) panel {
	p := panel{
		Code: fmt.Sprintf("%s-%d", screen.Code, number),
		Size: [2]int{screen.Width, screen.Height},
		Tags: screen.Tags,
	}
	if rng.Below(3) != 0 {
		p.Label = new(pick(rng, labels))
	}
	p.Audio = rng.Below(5) == 0
	if rng.Below(4) != 0 {
		p.Installed = new(fmt.Sprintf("20%d-0%d-%d", 10+rng.Below(16), 1+rng.Below(9), 10+rng.Below(19)))
	}
	for range 7 {
		p.Hours = append(p.Hours, [2]int{rng.Below(9), 18 + rng.Below(7)})
	}
	for _, name := range randomDayparts(rng) {
		r := rate{Daypart: name, CPM: screen.FloorCents + rng.Below(1500)}
		if rng.Below(2) != 0 {
			r.MinSpend = new(rng.Below(200_000))
		}
		p.Rates = append(p.Rates, r)
	}
	p.Weekly = screen.WeeklyImpressions + rng.Below(50_000)
	p.Blocked = make([]int, rng.Below(5))
	for i := range p.Blocked {
		p.Blocked[i] = rng.Below(24)
	}
	if rng.Below(3) != 0 {
		p.Photos = make([]photo, 1+rng.Below(3))
		for i := range p.Photos {
			p.Photos[i] = makePhoto(rng, p.Code, i+1)
		}
	}
	return p
}

func randomDayparts(rng *lib.Rng) []daypart {
	var chosen []daypart
	for _, name := range dayparts {
		if rng.Below(4) != 0 {
			chosen = append(chosen, name)
		}
	}
	return chosen
}

func makePhoto(rng *lib.Rng, code string, number int) photo {
	return photo{
		URL:    fmt.Sprintf("https://img.example.com/%s/%d.jpg?v=%d", code, number, rng.Below(1000)),
		Width:  400 * (1 + rng.Below(4)),
		Height: 300 * (1 + rng.Below(4)),
	}
}

func drawQuery(rng *lib.Rng) query {
	return query{
		minWeekly:     rng.Below(100_000),
		excludedVenue: pick(rng, lib.Venues),
		budget:        rng.Below(100_000),
		markupPct:     rng.Below(40),
	}
}

func marshal(v any) []byte {
	text, err := json.Marshal(v)
	if err != nil {
		log.Fatal(err)
	}
	return text
}

func main() {
	source := marshal(makeCatalogue(lib.MakePool(8000, 1)))

	lib.Run(func(i int) uint32 {
		q := drawQuery(lib.NewRng(uint32(i)))
		c, err := parseCatalogue(source)
		if err != nil {
			log.Fatal(err)
		}
		hash := lib.NewHash()
		text := marshal(makeReport(c, q))
		if i%8 == 7 {
			hash.AddBytes(text)
		} else {
			hash.AddInt(len(text))
		}
		return hash.Value()
	})
}
