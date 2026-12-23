package main

import (
	"cmp"
	"maps"
	"math"
	"slices"
	"strconv"

	lib "fivehead/lib/go"
)

const (
	dayCount       = 28
	auctionsPerDay = 10_000
	blockCount     = 6
	levelCount     = 4
)

type auction struct {
	country, venue string
	block          int
	floorCents     int
	highest        int // 0 if nobody bid
	second         int // 0 if fewer than two bid
}

type segment struct {
	highest, second []int
}

type floor struct {
	auctions, cents int
	expected        float64
}

type takings struct {
	sold, cents int
}

type countryReplay struct {
	auctions    int
	learnt, old takings
	levels      [levelCount]int // how many auctions got their floor from the n-th of their segments
}

// --- Learning

// keys returns the segments of an auction, from fine to coarse.
func (a *auction) keys() [levelCount]string {
	venue := a.country + "|" + a.venue
	return [levelCount]string{venue + "|" + strconv.Itoa(a.block), venue, a.country, "all"}
}

func groupBySegment(days [][]auction) map[string]*segment {
	segments := map[string]*segment{}
	for _, auctions := range days {
		for i := range auctions {
			a := &auctions[i]
			if a.highest == 0 {
				continue
			}
			for _, key := range a.keys() {
				s := segments[key]
				if s == nil {
					s = &segment{}
					segments[key] = s
				}
				s.highest = append(s.highest, a.highest)
				s.second = append(s.second, a.second)
			}
		}
	}
	return segments
}

func descending(a, b int) int { return cmp.Compare(b, a) }

// bestFloor returns the floor that would have earned the most.
func (s *segment) bestFloor() floor {
	slices.SortFunc(s.highest, descending)
	slices.SortFunc(s.second, descending)
	best, cents := 0, 0
	paidSecond, secondSum := 0, 0
	for n, bid := range s.highest {
		for paidSecond < len(s.second) && s.second[paidSecond] >= bid {
			secondSum += s.second[paidSecond]
			paidSecond++
		}
		// Among equal bids only the last counts every sale; those before it come out lower and do no harm.
		revenue := secondSum + bid*(n+1-paidSecond)
		if revenue >= best {
			best, cents = revenue, bid
		}
	}
	auctions := len(s.highest)
	return floor{auctions, cents, float64(best) / float64(auctions)}
}

func learn(segments map[string]*segment, least int) map[string]floor {
	floors := map[string]floor{}
	for key, s := range segments {
		if len(s.highest) >= least {
			floors[key] = s.bestFloor()
		}
	}
	return floors
}

// --- Replaying

func (t *takings) sell(a *auction, floorCents int) {
	if a.highest < floorCents {
		return
	}
	t.sold++
	t.cents += max(a.second, floorCents)
}

func replay(auctions []auction, floors map[string]floor) map[string]*countryReplay {
	replays := map[string]*countryReplay{}
	for _, country := range lib.Countries {
		replays[country] = &countryReplay{}
	}
	for i := range auctions {
		a := &auctions[i]
		country := replays[a.country]
		cents := a.floorCents
		for level, key := range a.keys() {
			if f, ok := floors[key]; ok {
				country.levels[level]++
				cents = f.cents
				break
			}
		}
		country.auctions++
		country.learnt.sell(a, cents)
		country.old.sell(a, a.floorCents)
	}
	return replays
}

// --- Setup

type market struct {
	rng          *lib.Rng
	countryWorth []float64
	venueWorth   []float64
	blockWorth   [blockCount]float64
}

func newMarket(rng *lib.Rng) *market {
	m := &market{rng: rng}
	for range lib.Countries {
		m.countryWorth = append(m.countryWorth, float64(80+rng.Below(240)))
	}
	for range lib.Venues {
		m.venueWorth = append(m.venueWorth, 0.5+rng.Float())
	}
	for b := range m.blockWorth {
		m.blockWorth[b] = 0.6 + float64(rng.Float()*0.8)
	}
	return m
}

func (m *market) drawAuction(day int) auction {
	rng := m.rng
	u := rng.Float()
	country := int(u * u * float64(len(lib.Countries)))
	v := rng.Float()
	venue := int(v * v * float64(len(lib.Venues)))
	block := rng.Below(blockCount)
	a := auction{country: lib.Countries[country], venue: lib.Venues[venue], block: block, floorCents: 30 + rng.Below(100)}
	worth := m.countryWorth[country] * m.venueWorth[venue] * m.blockWorth[block] * (1 + float64(0.01*float64(day)))
	for range rng.Below(7) {
		z := (rng.Float() + rng.Float() + rng.Float() + rng.Float() - 2) * 0.9
		bid := int(math.Floor(worth * lib.Exp(z)))
		if bid > a.highest {
			a.highest, a.second = bid, a.highest
		} else if bid > a.second {
			a.second = bid
		}
	}
	return a
}

func drawHistory() [][]auction {
	m := newMarket(lib.NewRng(91))
	history := make([][]auction, dayCount)
	for day := range history {
		history[day] = make([]auction, auctionsPerDay)
		for n := range history[day] {
			history[day][n] = m.drawAuction(day)
		}
	}
	return history
}

func main() {
	history := drawHistory()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		day := 14 + rng.Below(14)
		learningDays := 7 + rng.Below(8)
		least := 60 + rng.Below(240)
		segments := groupBySegment(history[day-learningDays : day])
		floors := learn(segments, least)
		hash := lib.NewHash()
		hash.AddInt(len(segments))
		hash.AddInt(len(floors))
		for _, key := range slices.Sorted(maps.Keys(floors)) {
			f := floors[key]
			hash.AddString(key)
			hash.AddInt(f.auctions)
			hash.AddInt(f.cents)
			hash.AddFloat(f.expected)
		}
		replays := replay(history[day], floors)
		for _, country := range lib.Countries {
			r := replays[country]
			for _, n := range []int{r.auctions, r.learnt.sold, r.learnt.cents, r.old.sold, r.old.cents} {
				hash.AddInt(n)
			}
			for _, n := range r.levels {
				hash.AddInt(n)
			}
			lift := 0.0
			if r.old.cents > 0 {
				lift = float64(r.learnt.cents)/float64(r.old.cents) - 1
			}
			hash.AddFloat(lift)
		}
		return hash.Value()
	})
}
