package main

import (
	"fmt"
	"slices"
	"strings"

	lib "fivehead/lib/go"
)

const (
	rowCount      = 500_000
	screenCount   = 20_000
	campaignCount = 1500
	dayCount      = 90
	queryCount    = 10
	topCount      = 10
	minGroupRows  = 5
)

var (
	seasons  = []string{"spring", "summer", "autumn", "winter"}
	products = []string{"coffee", "shoes", "phone", "car", "bank", "travel", "juice", "games", "books", "music", "pizza", "garden"}
	words    = slices.Concat(seasons, products)
	seconds  = []int32{5, 10, 15, 20, 30}
)

type textColumn struct {
	values []string // the distinct values; a code is a place in this list
	codes  []uint16
	codeOf map[string]uint16
}

func newTextColumn() *textColumn {
	return &textColumn{codes: make([]uint16, rowCount), codeOf: map[string]uint16{}}
}

func (c *textColumn) set(row int, value string) {
	code, ok := c.codeOf[value]
	if !ok {
		code = uint16(len(c.values))
		c.values = append(c.values, value)
		c.codeOf[value] = code
	}
	c.codes[row] = code
}

type playTable struct {
	day, hour, seconds, impressions, cents             []int32
	country, city, venue, format, campaign, advertiser *textColumn
}

// filter keeps the rows that match, in place, and returns the part of rows that has them.
type filter interface{ narrow(rows []uint32) []uint32 }

type rangeFilter struct {
	column   []int32
	min, max int32
}

type oneOfFilter struct {
	column *textColumn
	values []string
}

type containsFilter struct {
	column *textColumn
	text   string
}

func (f rangeFilter) narrow(rows []uint32) []uint32 {
	kept := rows[:0]
	for _, row := range rows {
		if value := f.column[row]; value >= f.min && value <= f.max {
			kept = append(kept, row)
		}
	}
	return kept
}

func (f oneOfFilter) narrow(rows []uint32) []uint32 {
	return f.column.narrow(rows, func(value string) bool { return slices.Contains(f.values, value) })
}

func (f containsFilter) narrow(rows []uint32) []uint32 {
	return f.column.narrow(rows, func(value string) bool { return strings.Contains(value, f.text) })
}

func (c *textColumn) narrow(rows []uint32, isMatch func(value string) bool) []uint32 {
	matches := make([]bool, len(c.values))
	for code, value := range c.values {
		matches[code] = isMatch(value)
	}
	kept := rows[:0]
	for _, row := range rows {
		if matches[c.codes[row]] {
			kept = append(kept, row)
		}
	}
	return kept
}

type ranking int

const (
	byTotal ranking = iota
	byAverage
	byRows
)

type query struct {
	filters []filter
	a, b    *textColumn
	measure []int32
	ranking ranking
}

type group struct {
	labels  [2]string
	rows    int
	total   int
	average float64
}

type report struct {
	selected, groups int
	top              []group
}

func makePlays() *playTable {
	type campaign struct{ name, advertiser string }
	campaignRng := lib.NewRng(6)
	campaigns := make([]campaign, campaignCount)
	for c := range campaigns {
		name := fmt.Sprintf("%s %s %d", seasons[campaignRng.Below(4)], products[campaignRng.Below(12)], c)
		campaigns[c] = campaign{name, fmt.Sprintf("advertiser %d", campaignRng.Below(200))}
	}
	pool := lib.MakePool(screenCount, 5)
	rng := lib.NewRng(7)
	plays := &playTable{
		day:         make([]int32, rowCount),
		hour:        make([]int32, rowCount),
		seconds:     make([]int32, rowCount),
		impressions: make([]int32, rowCount),
		cents:       make([]int32, rowCount),
		country:     newTextColumn(),
		city:        newTextColumn(),
		venue:       newTextColumn(),
		format:      newTextColumn(),
		campaign:    newTextColumn(),
		advertiser:  newTextColumn(),
	}
	for row := range rowCount {
		u := rng.Float()
		screen := &pool[int(u*u*screenCount)]
		v := rng.Float()
		c := campaigns[int(v*v*campaignCount)]
		plays.day[row] = int32(row * dayCount / rowCount)
		plays.hour[row] = int32(screen.OpenHour + rng.Below(screen.CloseHour-screen.OpenHour))
		plays.seconds[row] = seconds[rng.Below(5)]
		plays.impressions[row] = int32(1 + screen.WeeklyImpressions*(50+rng.Below(100))/10_000)
		plays.cents[row] = int32(1 + screen.FloorCents*(100+rng.Below(200))/1000)
		plays.country.set(row, screen.Country)
		plays.city.set(row, screen.City)
		plays.venue.set(row, screen.Venue)
		plays.format.set(row, fmt.Sprintf("%dx%d", screen.Width, screen.Height))
		plays.campaign.set(row, c.name)
		plays.advertiser.set(row, c.advertiser)
	}
	return plays
}

func drawQuery(rng *lib.Rng, plays *playTable) query {
	hour := int32(rng.Below(16))
	hours := rangeFilter{plays.hour, hour, hour + 4 + int32(rng.Below(8))}
	day := int32(rng.Below(60))
	days := rangeFilter{plays.day, day, day + 14 + int32(rng.Below(28))}
	filters := []filter{hours, days, drawTextFilter(rng, plays)}
	first := rng.Below(3)
	textColumns := []*textColumn{plays.country, plays.city, plays.venue, plays.format, plays.campaign, plays.advertiser}
	a := rng.Below(6)
	b := (a + 1 + rng.Below(5)) % 6
	return query{
		filters: slices.Concat(filters[first:], filters[:first]),
		a:       textColumns[a],
		b:       textColumns[b],
		measure: [][]int32{plays.cents, plays.impressions, plays.seconds}[rng.Below(3)],
		ranking: ranking(rng.Below(3)),
	}
}

func drawTextFilter(rng *lib.Rng, plays *playTable) filter {
	if rng.Below(2) == 0 {
		values := make([]string, 3+rng.Below(4))
		for i := range values {
			values[i] = lib.Countries[rng.Below(12)]
		}
		return oneOfFilter{plays.country, values}
	}
	return containsFilter{plays.campaign, words[rng.Below(16)]}
}

func (g *group) value(by ranking) float64 {
	switch by {
	case byTotal:
		return float64(g.total)
	case byAverage:
		return g.average
	default:
		return float64(g.rows)
	}
}

func (q *query) run() report {
	selected := make([]uint32, rowCount)
	for row := range selected {
		selected[row] = uint32(row)
	}
	for _, f := range q.filters {
		selected = f.narrow(selected)
	}

	sizeB := len(q.b.values)
	rows := make([]int32, len(q.a.values)*sizeB)
	totals := make([]int, len(rows))
	for _, row := range selected {
		g := int(q.a.codes[row])*sizeB + int(q.b.codes[row])
		rows[g]++
		totals[g] += int(q.measure[row])
	}

	groups := 0
	var top []group
	for g, count := range rows {
		if count == 0 {
			continue
		}
		groups++
		if count < minGroupRows {
			continue
		}
		candidate := group{rows: int(count), total: totals[g], average: float64(totals[g]) / float64(count)}
		at := len(top)
		for at > 0 && top[at-1].value(q.ranking) < candidate.value(q.ranking) {
			at--
		}
		if at == topCount {
			continue
		}
		candidate.labels = [2]string{q.a.values[g/sizeB], q.b.values[g%sizeB]}
		top = slices.Insert(top, at, candidate)
		top = top[:min(len(top), topCount)]
	}
	return report{len(selected), groups, top}
}

func main() {
	plays := makePlays()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range queryCount {
			q := drawQuery(rng, plays)
			result := q.run()
			hash.AddInt(result.selected)
			hash.AddInt(result.groups)
			for _, g := range result.top {
				for _, label := range g.labels {
					hash.AddString(label)
				}
				hash.AddInt(g.rows)
				hash.AddInt(g.total)
				hash.AddFloat(g.average)
			}
		}
		return hash.Value()
	})
}
