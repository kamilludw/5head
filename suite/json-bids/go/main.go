package main

import (
	"encoding/json/v2"
	"fmt"
	"log"
	"maps"
	"math"
	"slices"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

const (
	now   = 1_798_000_000_000
	count = 4096
)

var (
	countryCodes = []string{"AUT", "BEL", "DNK", "EST", "ESP", "FIN", "FRA", "GBR", "IRL", "NLD", "NOR", "SWE"}
	// venueTypes is in the order of the pool's venues.
	venueTypes = []string{
		"transit.airports",
		"transit.buses.shelter",
		"leisure.cafes",
		"leisure.cinemas",
		"health.gyms",
		"retail.malls",
		"transit.subway",
		"office.lobbies",
		"retail.gas_stations",
		"leisure.bars",
		"transit.train_stations",
		"retail.convenience",
		"leisure.stadiums",
		"outdoor.urban_panels",
		"retail.grocery",
		"education.colleges",
	}
	categoryCodes = []string{"IAB7-39", "IAB7-42", "IAB8-5", "IAB8-18", "IAB9-7", "IAB11-4", "IAB14-1", "IAB23", "IAB25-3", "IAB26", "IAB24"}
	currencies    = []string{"EUR", "GBP", "DKK", "NOK", "SEK"}
	publishers    = []string{"Café Média", `Nordlicht "Außen"`, "Señal & Co", "Big Screen 🎬"}
	// defects are the ten ways in which one request in ten is broken.
	defects = []string{"cut", "type", "id", "dooh", "tmax", "at", "cur", "venue", "imp", "media"}
)

const userAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2"

type object = map[string]any

func pick(rng *lib.Rng, from []string) string { return from[rng.Below(len(from))] }

func repeat(count int, item func(n int) any) []any {
	items := make([]any, count)
	for n := range items {
		items[n] = item(n)
	}
	return items
}

// maybe returns nil every second time on average.
func maybe(rng *lib.Rng, value func() any) any {
	if rng.Below(2) != 0 {
		return nil
	}
	return value()
}

// compact removes the members that are nil.
func compact(o object) object {
	maps.DeleteFunc(o, func(_ string, value any) bool { return value == nil })
	return o
}

func makeRequest(rng *lib.Rng, s *lib.Screen) []byte {
	defect := ""
	if rng.Below(10) == 0 {
		defect = pick(rng, defects)
	}
	// The values are drawn in alphabetical order of their names, as in the other languages.
	request := object{}
	if defect == "at" {
		request["at"] = 7
	} else {
		request["at"] = maybe(rng, func() any { return 1 + rng.Below(3) })
	}
	request["badv"] = maybe(rng, func() any {
		return repeat(rng.Below(6), func(int) any { return fmt.Sprintf("brand%d.example", rng.Below(500)) })
	})
	request["bcat"] = maybe(rng, func() any {
		return repeat(rng.Below(8), func(int) any { return pick(rng, categoryCodes) })
	})
	if defect == "cur" {
		request["cur"] = []string{"XBT"}
	} else {
		request["cur"] = maybe(rng, func() any { return []string{pick(rng, currencies), "USD"} })
	}
	if rng.Below(8) != 0 {
		request["device"] = makeDevice(rng, s)
	}
	if defect != "dooh" {
		request["dooh"] = makeDooh(rng, s, defect)
	}
	if defect != "id" {
		request["id"] = makeID(rng)
	}
	if defect == "imp" {
		request["imp"] = []any{}
	} else {
		request["imp"] = repeat(1+rng.Below(4), func(n int) any { return makeImp(rng, s, n+1, defect) })
	}
	request["regs"] = object{"coppa": 0, "ext": object{"gdpr": rng.Below(2)}, "gpp_sid": []int{2, 6}}
	request["source"] = maybe(rng, func() any { return makeSource(rng) })
	request["test"] = maybe(rng, func() any { return rng.Below(2) })
	switch defect {
	case "tmax":
		request["tmax"] = 40
	case "type":
		request["tmax"] = "120"
	default:
		request["tmax"] = maybe(rng, func() any { return 100 + rng.Below(400) })
	}
	text := marshal(compact(request), json.Deterministic(true))
	if defect == "cut" {
		return text[:len(text)-1]
	}
	return text
}

func makeID(rng *lib.Rng) string {
	parts := make([]string, 4)
	for i := range parts {
		parts[i] = strconv.Itoa(10_000_000 + rng.Below(90_000_000))
	}
	return strings.Join(parts, "-")
}

func makeDevice(rng *lib.Rng, s *lib.Screen) object {
	return compact(object{
		"devicetype": 8,
		"geo": maybe(rng, func() any {
			return object{
				"city":    s.City,
				"country": countryCodes[slices.Index(lib.Countries, s.Country)],
				"lat":     int(math.Floor(s.Lat * 1_000_000)),
				"lon":     int(math.Floor(s.Lon * 1_000_000)),
				"type":    1,
			}
		}),
		"h":   s.Height,
		"ifa": makeID(rng),
		"ip":  fmt.Sprintf("10.%d.%d.%d", rng.Below(256), rng.Below(256), rng.Below(256)),
		"os":  "Linux",
		"ua":  userAgent,
		"w":   s.Width,
	})
}

func makeDooh(rng *lib.Rng, s *lib.Screen, defect string) object {
	venuetype := []string{"partner.custom", venueTypes[slices.Index(lib.Venues, s.Venue)]}
	if defect == "venue" {
		venuetype = []string{"space.station"}
	}
	return object{
		"domain":       "screens.example.com",
		"id":           s.Code,
		"name":         s.Name,
		"publisher":    object{"id": fmt.Sprintf("pub-%d", rng.Below(200)), "name": pick(rng, publishers)},
		"venuetype":    venuetype,
		"venuetypetax": 1,
	}
}

func makeSource(rng *lib.Rng) object {
	return object{
		"fd": 1,
		"schain": object{
			"complete": 1,
			"nodes": repeat(1+rng.Below(3), func(n int) any {
				return object{"asi": fmt.Sprintf("ssp%d.example", n), "hp": 1, "sid": strconv.Itoa(rng.Below(100_000))}
			}),
			"ver": "1.0",
		},
		"tid": makeID(rng),
	}
}

func makeImp(rng *lib.Rng, s *lib.Screen, number int, defect string) any {
	media := "none"
	if defect != "media" {
		media = "video"
		if rng.Below(3) == 0 {
			media = "banner"
		}
	}
	in := object{"id": strconv.Itoa(number), "instl": 1, "secure": 1}
	if media == "banner" {
		in["banner"] = object{"h": s.Height, "mimes": []string{"image/jpeg", "image/png"}, "w": s.Width}
	}
	in["bidfloor"] = maybe(rng, func() any { return rng.Below(20_000_000) - 500_000 })
	in["bidfloorcur"] = maybe(rng, func() any { return pick(rng, currencies) })
	in["dt"] = maybe(rng, func() any { return now/1000 + rng.Below(600) })
	in["pmp"] = maybe(rng, func() any {
		return object{
			"deals":           repeat(1+rng.Below(3), func(int) any { return makeDeal(rng) }),
			"private_auction": rng.Below(2),
		}
	})
	in["qty"] = maybe(rng, func() any { return object{"multiplier": 100 + rng.Below(20_000), "sourcetype": 1} })
	if media == "video" {
		in["video"] = compact(object{
			"h":           s.Height,
			"maxduration": maybe(rng, func() any { return 10 + rng.Below(20) }),
			"mimes":       []string{"video/mp4", "video/webm"},
			"minduration": maybe(rng, func() any { return 3 + rng.Below(9) }),
			"protocols":   []int{2, 3, 5, 6},
			"w":           s.Width,
		})
	}
	return compact(in)
}

func makeDeal(rng *lib.Rng) object {
	return compact(object{
		"at":       maybe(rng, func() any { return 1 + rng.Below(3) }),
		"bidfloor": maybe(rng, func() any { return rng.Below(20_000_000) }),
		"id":       fmt.Sprintf("deal-%d", rng.Below(5000)),
		"wseat": maybe(rng, func() any {
			return repeat(1+rng.Below(3), func(int) any { return fmt.Sprintf("seat-%d", rng.Below(90)) })
		}),
	})
}

func marshal(v any, options ...json.Options) []byte {
	text, err := json.Marshal(v, options...)
	if err != nil {
		log.Fatal(err)
	}
	return text
}

func main() {
	setup := lib.NewRng(3)
	pool := lib.MakePool(count, 1)
	requests := make([][]byte, count)
	for i := range requests {
		requests[i] = makeRequest(setup, &pool[i])
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		start := lib.NewRng(uint32(i)).Below(count)
		for k := range 3000 {
			accepted, rejected := translate(requests[(start+k)%count], now+60_000*i+k)
			var reply []byte
			if rejected != nil {
				reply = marshal(rejected)
			} else {
				reply = marshal(accepted)
			}
			if i%8 == 7 {
				hash.AddBytes(reply)
			} else {
				hash.AddInt(len(reply))
			}
		}
		return hash.Value()
	})
}
