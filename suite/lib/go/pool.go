package lib

import (
	"fmt"
	"strings"
)

// Screen is one digital screen in the fake inventory pool.
type Screen struct {
	ID                int
	Code              string
	Name              string
	Country           string
	City              string
	Lat, Lon          float64
	Venue             string
	Width, Height     int
	FloorCents        int
	WeeklyImpressions int
	OpenHour          int
	CloseHour         int    // exclusive; at most 24
	BlockedCategories uint32 // bit c is set if advertiser category c may not run here
	Tags              []string
}

const (
	CategoryCount = 24
	CityCount     = 120
)

var (
	Countries = []string{"AT", "BE", "DK", "EE", "ES", "FI", "FR", "GB", "IE", "NL", "NO", "SE"}
	Venues    = []string{"airport", "bus_shelter", "cafe", "cinema", "gym", "mall", "metro", "office", "petrol", "pub", "rail", "retail", "stadium", "street", "supermarket", "university"}
	Tags      = []string{"24h", "accessible", "atrium", "audio", "bright", "canopy", "central", "corner", "curved", "dimmed", "double", "eyelevel", "food", "footfall", "heritage", "highway", "indoor", "landmark", "leisure", "night", "outdoor", "park", "premium", "queue", "riverside", "roadside", "school", "seaside", "station", "tourist", "transit", "weekend"}
	sizes     = [][2]int{{1080, 1920}, {1920, 1080}, {768, 1366}, {1280, 720}, {2160, 3840}}
	syllables = []string{"bar", "cor", "dun", "el", "fen", "gar", "hol", "ing", "jor", "kir", "lun", "mar", "nor", "os", "pel", "quin", "ros", "sund", "tor", "ul", "ver", "wick", "yar", "zel"}
	streets   = []string{"Harbour", "Station", "Market", "Church", "Mill", "Castle", "Bridge", "Garden", "King", "Queen", "North", "South"}
)

type city struct {
	name, country string
	lat, lon      float64
}

func makeCities() []city {
	rng := NewRng(7)
	cities := make([]city, CityCount)
	for i := range cities {
		name := syllables[rng.Below(24)] + syllables[rng.Below(24)] + syllables[rng.Below(24)]
		cities[i] = city{
			name:    fmt.Sprintf("%s%s-%d", strings.ToUpper(name[:1]), name[1:], i),
			country: Countries[i%len(Countries)],
			lat:     37 + float64(rng.Float()*28),
			lon:     -9 + float64(rng.Float()*38),
		}
	}
	return cities
}

// MakePool returns the same pool in every language for the same count and seed.
func MakePool(count int, seed uint32) []Screen {
	cities := makeCities()
	rng := NewRng(seed)
	pool := make([]Screen, count)
	for i := range pool {
		// Squaring skews screens towards the first cities.
		u := rng.Float()
		c := cities[int(u*u*CityCount)]
		angle := rng.Float() * 6.283185307179586
		distance := rng.Float() * 0.15
		size := sizes[rng.Below(5)]
		openHour := 0
		if rng.Below(4) != 0 {
			openHour = 5 + rng.Below(4)
		}
		s := Screen{
			ID:                i + 1,
			Code:              fmt.Sprintf("SCR-%06d", i+1),
			Name:              fmt.Sprintf("%s Street %d", streets[rng.Below(12)], 1+rng.Below(300)),
			Country:           c.country,
			City:              c.name,
			Lat:               c.lat + float64(distance*Sin(angle)),
			Lon:               c.lon + float64(distance*Cos(angle)),
			Venue:             Venues[rng.Below(16)],
			Width:             size[0],
			Height:            size[1],
			FloorCents:        50 + rng.Below(1950),
			WeeklyImpressions: 500 + rng.Below(1000)*rng.Below(400),
			OpenHour:          openHour,
			CloseHour:         24,
		}
		if openHour != 0 {
			s.CloseHour = 20 + rng.Below(5)
		}
		s.BlockedCategories = rng.Next() & rng.Next() & rng.Next() & 0xffffff
		s.Tags = makeTags(rng)
		pool[i] = s
	}
	return pool
}

func makeTags(rng *Rng) []string {
	start := rng.Below(32)
	tags := make([]string, rng.Below(5))
	for k := range tags {
		tags[k] = Tags[(start+k*7)%32]
	}
	return tags
}

// HourlyImpressions returns what to expect in each hour of the week, Monday 00:00 first; 0 while the screen is off.
func HourlyImpressions(s *Screen) []int32 {
	rng := NewRng(uint32(s.ID))
	hours := make([]int32, 168)
	for h := range hours {
		hour := h % 24
		if hour < s.OpenHour || hour >= s.CloseHour {
			continue
		}
		commute, weekend := 1, 3
		if hour == 8 || hour == 17 {
			commute = 3
		}
		if h >= 120 {
			weekend = 2
		}
		hours[h] = int32(s.WeeklyImpressions * commute * weekend * (50 + rng.Below(100)) / 50_000)
	}
	return hours
}

func HashScreen(h *Hash, s *Screen) {
	h.AddInt(s.ID)
	for _, text := range append([]string{s.Code, s.Name, s.Country, s.City, s.Venue}, s.Tags...) {
		h.AddString(text)
	}
	h.AddFloat(s.Lat)
	h.AddFloat(s.Lon)
	for _, n := range []int{s.Width, s.Height, s.FloorCents, s.WeeklyImpressions, s.OpenHour, s.CloseHour} {
		h.AddInt(n)
	}
	h.Add(s.BlockedCategories)
}
