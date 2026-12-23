package main

import (
	"fmt"
	"slices"

	lib "fivehead/lib/go"
)

type condition interface {
	holds(l *live) bool
}

type (
	sky         []string
	temperature struct{ from, to int }
	matchLive   struct{}
	matchSoon   struct{}
	stockLevel  struct{ atLeast int }
	discount    struct{ atLeastPct int }
	hours       struct{ from, to int }
	venue       []string
)

type variant struct {
	id   string
	when []condition
}

type campaign struct {
	id, sku  string
	maxAge   maxAge
	variants []variant // in order of preference; the last one has no conditions
}

// maxAge is in seconds.
type maxAge struct{ weather, fixtures, stock int }

type decision struct {
	Screen   string   `json:"screen"`
	Campaign string   `json:"campaign"`
	Variant  string   `json:"variant"`
	Rank     int      `json:"rank"`
	Show     show     `json:"show"`
	Stale    []string `json:"stale"`
	Until    int      `json:"until"`
}

type show struct {
	City      string `json:"city"`
	Sky       string `json:"sky,omitzero"`
	TempDeci  *int   `json:"tempDeci,omitzero"`
	Match     string `json:"match,omitzero"`
	Available *int   `json:"available,omitzero"`
	Cents     *int   `json:"cents,omitzero"`
	WasCents  *int   `json:"wasCents,omitzero"`
}

var campaigns = []campaign{
	{
		id: "rainwear", sku: "umbrella", maxAge: maxAge{weather: 3600, fixtures: 900, stock: 7200},
		variants: []variant{
			{"rain-deal", []condition{sky{"rain", "snow"}, stockLevel{5}, discount{20}}},
			{"rain-nearby", []condition{sky{"rain", "snow"}, stockLevel{1}}},
			{"grey-commute", []condition{sky{"cloud", "fog"}, venue{"bus_shelter", "metro", "rail", "street"}}},
			{"dry-deal", []condition{discount{30}}},
			{"cold-snap", []condition{temperature{-600, 50}}},
			{"brand", nil},
		},
	},
	{
		id: "cold-drinks", sku: "lemonade", maxAge: maxAge{weather: 5400, fixtures: 600, stock: 3600},
		variants: []variant{
			{"heatwave", []condition{temperature{280, 600}, stockLevel{10}}},
			{"sunny-match", []condition{sky{"sun"}, matchLive{}}},
			{"warm-deal", []condition{temperature{200, 600}, discount{15}}},
			{"evening", []condition{hours{17, 23}, venue{"cinema", "mall", "pub", "stadium"}}},
			{"in-stock", []condition{stockLevel{20}}},
			{"brand", nil},
		},
	},
	{
		id: "match-day", sku: "scarf", maxAge: maxAge{weather: 7200, fixtures: 1800, stock: 7200},
		variants: []variant{
			{"live-score", []condition{matchLive{}, venue{"gym", "metro", "pub", "stadium", "street"}}},
			{"kick-off-soon", []condition{matchSoon{}, stockLevel{1}}},
			{"cold-stand", []condition{temperature{-600, 80}, stockLevel{1}}},
			{"after-work", []condition{hours{16, 20}, discount{10}}},
			{"brand", nil},
		},
	},
	{
		id: "coffee", sku: "flat-white", maxAge: maxAge{weather: 1800, fixtures: 1200, stock: 5400},
		variants: []variant{
			{"frosty", []condition{temperature{-600, 30}, hours{5, 20}}},
			{"rainy-break", []condition{sky{"rain", "fog"}, venue{"office", "retail", "university"}}},
			{"half-time", []condition{matchLive{}, venue{"pub", "stadium"}}},
			{"offer", []condition{discount{25}, stockLevel{1}}},
			{"morning", []condition{hours{5, 11}}},
			{"brand", nil},
		},
	},
}

const (
	hour = 3600
	soon = 4 * hour
)

// utcOffsets are the hours ahead of UTC, where that is not 1.
var utcOffsets = map[string]int{"EE": 2, "FI": 2, "GB": 0, "IE": 0}

// live is what a rule may look at, with stale data already gone. What is absent is nil.
type live struct {
	now, hour int
	venue     string
	weather   *weather
	match     *match
	available *int
	price     *price
}

// freshness rejects expired data, and keeps what expired and when the rest will.
type freshness struct {
	now, until int
	stale      []string
}

func (f *freshness) accept(feed string, expires int) bool {
	if expires <= f.now {
		f.stale = append(f.stale, feed)
		return false
	}
	f.until = min(f.until, expires)
	return true
}

func decide(s *lib.Screen, c *campaign, f *feeds, now int) decision {
	fresh := freshness{now: now, until: (now/hour + 1) * hour}
	l := lookUp(s, c, f, &fresh)
	rank := slices.IndexFunc(c.variants, func(v variant) bool {
		return !slices.ContainsFunc(v.when, func(cond condition) bool { return !cond.holds(&l) })
	})
	shown := show{City: s.City, Available: l.available}
	if l.weather != nil {
		shown.Sky, shown.TempDeci = l.weather.sky, &l.weather.tempDeci
	}
	if l.match != nil {
		shown.Match = l.match.describe()
	}
	if l.price != nil {
		shown.Cents, shown.WasCents = &l.price.cents, l.price.wasCents
	}
	return decision{s.Code, c.id, c.variants[rank].id, rank, shown, fresh.stale, fresh.until}
}

func lookUp(s *lib.Screen, c *campaign, f *feeds, fresh *freshness) live {
	offset, ok := utcOffsets[s.Country]
	if !ok {
		offset = 1
	}
	l := live{now: fresh.now, hour: (fresh.now/hour + offset) % 24, venue: s.Venue}
	if w := f.weather.byKey[s.City]; w != nil && fresh.accept("weather", w.at+c.maxAge.weather) {
		l.weather = w
	}
	if m := currentMatch(f.fixtures.byKey[s.Country], fresh.now); m != nil && fresh.accept("fixtures", m.at+c.maxAge.fixtures) {
		l.match = m
	}
	if st := f.stock.byKey[s.City]; st != nil && fresh.accept("stock", st.at+c.maxAge.stock) {
		if available, ok := st.available[c.sku]; ok {
			l.available = &available
		}
	}
	if p := f.prices.byKey[s.Country][c.sku]; p != nil && fresh.accept("prices", p.validUntil) {
		l.price = p
	}
	return l
}

func currentMatch(matches []*match, now int) *match {
	for _, m := range matches {
		if m.score != nil {
			return m
		}
	}
	for _, m := range matches {
		if m.kickoff > now {
			return m
		}
	}
	return nil
}

func (c sky) holds(l *live) bool { return l.weather != nil && slices.Contains(c, l.weather.sky) }

func (c temperature) holds(l *live) bool {
	return l.weather != nil && l.weather.tempDeci >= c.from && l.weather.tempDeci < c.to
}

func (matchLive) holds(l *live) bool { return l.match != nil && l.match.score != nil }

func (matchSoon) holds(l *live) bool {
	return l.match != nil && l.match.score == nil && l.match.kickoff-l.now <= soon
}

func (c stockLevel) holds(l *live) bool { return l.available != nil && *l.available >= c.atLeast }

func (c discount) holds(l *live) bool { return l.price != nil && l.price.discountPct >= c.atLeastPct }

func (c hours) holds(l *live) bool { return l.hour >= c.from && l.hour < c.to }

func (c venue) holds(l *live) bool { return slices.Contains(c, l.venue) }

func (m *match) describe() string {
	if m.score == nil {
		return m.home + " v " + m.away
	}
	return fmt.Sprintf("%s %d–%d %s", m.home, m.score.Home, m.score.Away, m.away)
}
