package main

import (
	"cmp"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"fmt"
	"log"
	"maps"
	"math"
	"os"
	"slices"
)

const (
	periodFrom, periodTo     = "2026-11-01", "2026-11-30"
	south, north, west, east = 45, 62, -5, 25
	minWeekly                = 5000
	maxGroups                = 40
	topScreens               = 3
)

type screenResult struct {
	Code         string `json:"code"`
	Name         string `json:"name"`
	City         string `json:"city"`
	Size         string `json:"size"`
	Bookings     int    `json:"bookings"`
	RevenueCents int    `json:"revenueCents"`
}

type groupKey struct{ country, venue string }

type group struct {
	groupKey
	bookings, impressions, revenueCents int
	campaigns, advertisers              map[string]struct{}
	screens                             []screenResult
}

type report struct {
	Network      string        `json:"network"`
	ExportedAt   string        `json:"exportedAt"`
	Period       period        `json:"period"`
	Screens      int           `json:"screens"`
	Bookings     int           `json:"bookings"`
	RevenueCents int           `json:"revenueCents"`
	Groups       []reportGroup `json:"groups"`
}

type period struct {
	From string `json:"from"`
	To   string `json:"to"`
}

type reportGroup struct {
	Country      string         `json:"country"`
	Venue        string         `json:"venue"`
	Screens      int            `json:"screens"`
	Bookings     int            `json:"bookings"`
	Impressions  int            `json:"impressions"`
	RevenueCents int            `json:"revenueCents"`
	Campaigns    int            `json:"campaigns"`
	Advertisers  []string       `json:"advertisers"`
	Top          []screenResult `json:"top"`
}

func isWanted(s *screen) bool {
	return s.Place.Lat >= south && s.Place.Lat <= north && s.Place.Lon >= west && s.Place.Lon <= east &&
		!slices.Contains(s.Tags, "dimmed") &&
		s.WeeklyImpressions >= minWeekly &&
		(s.ClosedUntil == nil || *s.ClosedUntil < periodFrom)
}

func counts(b *booking, s *screen) bool {
	return (b.Status == confirmed || b.Status == live) &&
		b.From <= periodTo && b.To >= periodFrom &&
		b.CPMCents >= s.FloorCents
}

func groupScreens(screens []screen) []*group {
	groups := map[groupKey]*group{}
	for i := range screens {
		s := &screens[i]
		if !isWanted(s) {
			continue
		}
		var bookings []*booking
		for j := range s.Bookings {
			if counts(&s.Bookings[j], s) {
				bookings = append(bookings, &s.Bookings[j])
			}
		}
		if len(bookings) == 0 {
			continue
		}

		key := groupKey{s.Place.Country, s.Venue}
		g, ok := groups[key]
		if !ok {
			g = &group{groupKey: key, campaigns: map[string]struct{}{}, advertisers: map[string]struct{}{}}
			groups[key] = g
		}
		result := screenResult{
			Code:     s.Code,
			Name:     s.Name,
			City:     s.Place.City,
			Size:     fmt.Sprintf("%dx%d", s.Size.Width, s.Size.Height),
			Bookings: len(bookings),
		}
		for _, b := range bookings {
			impressions := int(math.Floor(float64(s.WeeklyImpressions) * b.Share))
			g.impressions += impressions
			result.RevenueCents += impressions * b.CPMCents / 1000
			g.campaigns[b.Campaign] = struct{}{}
			g.advertisers[b.Advertiser] = struct{}{}
		}
		g.bookings += result.Bookings
		g.revenueCents += result.RevenueCents
		g.screens = append(g.screens, result)
	}
	return slices.Collect(maps.Values(groups))
}

func makeReport(e *export) report {
	groups := groupScreens(e.Screens)
	slices.SortFunc(groups, func(a, b *group) int {
		return cmp.Or(cmp.Compare(b.revenueCents, a.revenueCents), cmp.Compare(a.country, b.country), cmp.Compare(a.venue, b.venue))
	})
	r := report{Network: e.Network, ExportedAt: e.ExportedAt, Period: period{periodFrom, periodTo}}
	for _, g := range groups {
		r.Screens += len(g.screens)
		r.Bookings += g.bookings
		r.RevenueCents += g.revenueCents
	}
	for _, g := range groups[:min(maxGroups, len(groups))] {
		slices.SortFunc(g.screens, func(a, b screenResult) int {
			return cmp.Or(cmp.Compare(b.RevenueCents, a.RevenueCents), cmp.Compare(a.Code, b.Code))
		})
		r.Groups = append(r.Groups, reportGroup{
			Country:      g.country,
			Venue:        g.venue,
			Screens:      len(g.screens),
			Bookings:     g.bookings,
			Impressions:  g.impressions,
			RevenueCents: g.revenueCents,
			Campaigns:    len(g.campaigns),
			Advertisers:  slices.Sorted(maps.Keys(g.advertisers)),
			Top:          g.screens[:min(topScreens, len(g.screens))],
		})
	}
	return r
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 2 {
		log.Fatal("usage: cli-query <file>")
	}
	text, err := os.ReadFile(os.Args[1])
	if err != nil {
		log.Fatal(err)
	}
	var e export
	if err := json.Unmarshal(text, &e); err != nil {
		log.Fatal(err)
	}
	answer, err := json.Marshal(makeReport(&e), jsontext.WithIndent("  "))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(string(answer))
}
