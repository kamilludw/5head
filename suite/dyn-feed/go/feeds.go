package main

import (
	"cmp"
	"encoding/json/v2"
	"slices"
)

type weather struct {
	at       int
	sky      string
	tempDeci int
}

// match is live if it has a score.
type match struct {
	id, at, kickoff int
	home, away      string
	score           *score
}

type stock struct {
	at        int
	available map[string]int
}

type price struct {
	cents       int
	wasCents    *int
	discountPct int
	validUntil  int
}

type feed[T any] struct {
	status         string
	kept, rejected int
	byKey          map[string]T
}

type feeds struct {
	weather  feed[*weather]
	fixtures feed[[]*match]
	stock    feed[*stock]
	prices   feed[map[string]*price]
}

// The raw types are what the providers send.

type rawWeather struct {
	Observations []rawObservation `json:"observations"`
}

type rawObservation struct {
	City     string `json:"city"`
	At       int    `json:"at"`
	Code     string `json:"code"`
	TempDeci *int   `json:"tempDeci"`
}

type rawFixtures struct {
	Matches []rawMatch `json:"matches"`
}

type rawMatch struct {
	ID        int    `json:"id"`
	Country   string `json:"country"`
	Home      string `json:"home"`
	Away      string `json:"away"`
	Kickoff   int    `json:"kickoff"`
	Status    string `json:"status"`
	Score     *score `json:"score"`
	UpdatedAt int    `json:"updatedAt"`
}

type score struct {
	Home int `json:"home"`
	Away int `json:"away"`
}

type rawStock struct {
	Stores []rawStore `json:"stores"`
}

type rawStore struct {
	City      string     `json:"city"`
	UpdatedAt int        `json:"updatedAt"`
	Levels    []rawLevel `json:"levels"`
}

type rawLevel struct {
	Sku      string `json:"sku"`
	Qty      int    `json:"qty"`
	Reserved *int   `json:"reserved"`
}

type rawPrices struct {
	Prices []rawPrice `json:"prices"`
}

type rawPrice struct {
	Country    string `json:"country"`
	Sku        string `json:"sku"`
	Cents      int    `json:"cents"`
	ListCents  *int   `json:"listCents"`
	ValidUntil int    `json:"validUntil"`
}

type snapshot struct {
	weather, fixtures, stock, prices []byte
}

func loadFeeds(s snapshot) feeds {
	return feeds{
		weather:  load(s.weather, normaliseWeather),
		fixtures: load(s.fixtures, normaliseFixtures),
		stock:    load(s.stock, normaliseStock),
		prices:   load(s.prices, normalisePrices),
	}
}

func load[R, T any](text []byte, normalise func(raw R) feed[T]) feed[T] {
	var raw R
	if err := json.Unmarshal(text, &raw); err != nil {
		return feed[T]{status: "unavailable"}
	}
	return normalise(raw)
}

var skyOfCode = map[string]string{
	"clear":    "sun",
	"fair":     "sun",
	"partly":   "cloud",
	"overcast": "cloud",
	"drizzle":  "rain",
	"showers":  "rain",
	"sleet":    "snow",
	"snow":     "snow",
	"mist":     "fog",
}

func normaliseWeather(raw rawWeather) feed[*weather] {
	result := feed[*weather]{status: "ok", byKey: map[string]*weather{}}
	for _, o := range raw.Observations {
		sky, ok := skyOfCode[o.Code]
		if !ok || o.TempDeci == nil || max(*o.TempDeci, -*o.TempDeci) > 600 {
			result.rejected++
			continue
		}
		result.kept++
		if known := result.byKey[o.City]; known == nil || known.at < o.At {
			result.byKey[o.City] = &weather{o.At, sky, *o.TempDeci}
		}
	}
	return result
}

func normaliseFixtures(raw rawFixtures) feed[[]*match] {
	result := feed[[]*match]{status: "ok", byKey: map[string][]*match{}}
	for _, r := range raw.Matches {
		m := &match{id: r.ID, at: r.UpdatedAt, kickoff: r.Kickoff, home: r.Home, away: r.Away}
		switch {
		case r.Status == "final" || r.Status == "postponed":
			continue
		case r.Status == "live" && r.Score != nil:
			m.score = r.Score
		case r.Status != "scheduled":
			result.rejected++
			continue
		}
		result.kept++
		result.byKey[r.Country] = append(result.byKey[r.Country], m)
	}
	for _, matches := range result.byKey {
		slices.SortFunc(matches, func(a, b *match) int {
			return cmp.Or(cmp.Compare(a.kickoff, b.kickoff), cmp.Compare(a.id, b.id))
		})
	}
	return result
}

func normaliseStock(raw rawStock) feed[*stock] {
	result := feed[*stock]{status: "ok", byKey: map[string]*stock{}}
	for _, store := range raw.Stores {
		available := map[string]int{}
		for _, level := range store.Levels {
			if level.Qty < 0 {
				result.rejected++
				continue
			}
			result.kept++
			reserved := 0
			if level.Reserved != nil {
				reserved = *level.Reserved
			}
			available[level.Sku] = max(0, level.Qty-reserved)
		}
		if known := result.byKey[store.City]; known == nil || known.at < store.UpdatedAt {
			result.byKey[store.City] = &stock{store.UpdatedAt, available}
		}
	}
	return result
}

func normalisePrices(raw rawPrices) feed[map[string]*price] {
	result := feed[map[string]*price]{status: "ok", byKey: map[string]map[string]*price{}}
	for _, r := range raw.Prices {
		if r.Cents <= 0 {
			result.rejected++
			continue
		}
		result.kept++
		p := &price{cents: r.Cents, validUntil: r.ValidUntil}
		if r.ListCents != nil && *r.ListCents > r.Cents {
			p.wasCents = r.ListCents
			p.discountPct = (*r.ListCents - r.Cents) * 100 / *r.ListCents
		}
		if result.byKey[r.Country] == nil {
			result.byKey[r.Country] = map[string]*price{}
		}
		result.byKey[r.Country][r.Sku] = p
	}
	return result
}
