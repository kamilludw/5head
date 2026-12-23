package main

import (
	"cmp"
	"maps"
	"slices"
)

type query struct {
	minWeekly     int
	excludedVenue string
	budget        int
	markupPct     int
}

type totals struct {
	Panels int `json:"panels"`
	Weekly int `json:"weekly"`
}

func (t *totals) add(other totals) {
	t.Panels += other.Panels
	t.Weekly += other.Weekly
}

type report struct {
	Owner       string `json:"owner"`
	GeneratedAt int    `json:"generatedAt"`
	totals
	Countries []countryGroup    `json:"countries"`
	Networks  []*networkSummary `json:"networks"`
}

type countryGroup struct {
	Country string `json:"country"`
	totals
	Cities []cityGroup `json:"cities"`
}

type cityGroup struct {
	City string `json:"city"`
	totals
	Venues []venueGroup `json:"venues"`
}

type venueGroup struct {
	Venue string `json:"venue"`
	totals
	LowestCPM  *int    `json:"lowestCpm,omitzero"`
	HighestCPM *int    `json:"highestCpm,omitzero"`
	Items      []*item `json:"items"`
}

type item struct {
	ID          string   `json:"id"`
	Title       *string  `json:"title,omitzero"`
	Network     int      `json:"network"`
	Site        string   `json:"site"`
	Street      string   `json:"street"`
	Zip         *string  `json:"zip,omitzero"`
	Lat         int      `json:"lat"`
	Lon         int      `json:"lon"`
	Width       int      `json:"width"`
	Height      int      `json:"height"`
	Orientation string   `json:"orientation"`
	Audio       bool     `json:"audio"`
	Since       *string  `json:"since,omitzero"`
	OpenHours   int      `json:"openHours"`
	Weekly      int      `json:"weekly"`
	BlockedMask int      `json:"blockedMask"`
	CPM         cpms     `json:"cpm"`
	Tags        []string `json:"tags,omitempty"`
	Photo       string   `json:"photo,omitzero"`
	Notes       *string  `json:"notes,omitzero"`
}

type cpms struct {
	Morning *int `json:"morning,omitzero"`
	Day     *int `json:"day,omitzero"`
	Evening *int `json:"evening,omitzero"`
	Night   *int `json:"night,omitzero"`
}

type networkSummary struct {
	ID    int     `json:"id"`
	Name  string  `json:"name"`
	Email string  `json:"email"`
	Phone *string `json:"phone,omitzero"`
	Sites int     `json:"sites"`
	totals
}

func makeReport(c *catalogue, q query) report {
	byCountry := map[string]map[string]map[string][]*item{}
	r := report{Owner: c.Owner, GeneratedAt: c.GeneratedAt}
	for i := range c.Networks {
		n := &c.Networks[i]
		summary := &networkSummary{ID: n.ID, Name: n.Name, Email: n.Contact.Email, Phone: n.Contact.Phone, Sites: len(n.Sites)}
		r.Networks = append(r.Networks, summary)
		for j := range n.Sites {
			s := &n.Sites[j]
			if s.Venue == q.excludedVenue {
				continue
			}
			for k := range s.Panels {
				p := &s.Panels[k]
				if p.Weekly < q.minWeekly {
					continue
				}
				summary.add(totals{1, p.Weekly})
				byCity := byCountry[s.Address.Country]
				if byCity == nil {
					byCity = map[string]map[string][]*item{}
					byCountry[s.Address.Country] = byCity
				}
				byVenue := byCity[s.Address.City]
				if byVenue == nil {
					byVenue = map[string][]*item{}
					byCity[s.Address.City] = byVenue
				}
				byVenue[s.Venue] = append(byVenue[s.Venue], toItem(n, s, p, q))
			}
		}
	}
	slices.SortFunc(r.Networks, func(a, b *networkSummary) int {
		return cmp.Or(cmp.Compare(b.Weekly, a.Weekly), cmp.Compare(a.ID, b.ID))
	})
	for _, country := range slices.Sorted(maps.Keys(byCountry)) {
		group := toCountryGroup(country, byCountry[country])
		r.add(group.totals)
		r.Countries = append(r.Countries, group)
	}
	return r
}

func toCountryGroup(country string, byCity map[string]map[string][]*item) countryGroup {
	group := countryGroup{Country: country}
	for _, name := range slices.Sorted(maps.Keys(byCity)) {
		city := cityGroup{City: name}
		for _, venue := range slices.Sorted(maps.Keys(byCity[name])) {
			venues := toVenueGroup(venue, byCity[name][venue])
			city.add(venues.totals)
			city.Venues = append(city.Venues, venues)
		}
		group.add(city.totals)
		group.Cities = append(group.Cities, city)
	}
	return group
}

func toVenueGroup(venue string, items []*item) venueGroup {
	slices.SortFunc(items, func(a, b *item) int {
		return cmp.Or(cmp.Compare(b.Weekly, a.Weekly), cmp.Compare(a.ID, b.ID))
	})
	group := venueGroup{Venue: venue, Items: items}
	for _, it := range items {
		group.add(totals{1, it.Weekly})
		for _, cpm := range []*int{it.CPM.Morning, it.CPM.Day, it.CPM.Evening, it.CPM.Night} {
			if cpm == nil {
				continue
			}
			if group.LowestCPM == nil || *cpm < *group.LowestCPM {
				group.LowestCPM = cpm
			}
			if group.HighestCPM == nil || *cpm > *group.HighestCPM {
				group.HighestCPM = cpm
			}
		}
	}
	return group
}

func toItem(n *network, s *site, p *panel, q query) *item {
	it := &item{
		ID:          p.Code,
		Title:       p.Label,
		Network:     n.ID,
		Site:        s.Ref,
		Street:      s.Address.Street,
		Zip:         s.Address.Zip,
		Lat:         s.Position[0],
		Lon:         s.Position[1],
		Width:       p.Size[0],
		Height:      p.Size[1],
		Orientation: "landscape",
		Audio:       p.Audio,
		Since:       p.Installed,
		Weekly:      p.Weekly,
		Tags:        p.Tags,
		Notes:       s.Notes,
	}
	if it.Height > it.Width {
		it.Orientation = "portrait"
	}
	for _, hours := range p.Hours {
		it.OpenHours += hours[1] - hours[0]
	}
	for _, category := range p.Blocked {
		it.BlockedMask |= 1 << category
	}
	for _, r := range p.Rates {
		if r.MinSpend != nil && *r.MinSpend > q.budget {
			continue
		}
		cpm := new(r.CPM * (100 + q.markupPct) / 100)
		switch r.Daypart {
		case morning:
			it.CPM.Morning = cpm
		case day:
			it.CPM.Day = cpm
		case evening:
			it.CPM.Evening = cpm
		case night:
			it.CPM.Night = cpm
		}
	}
	largest := 0
	for _, photo := range p.Photos {
		if size := photo.Width * photo.Height; size > largest {
			largest = size
			it.Photo = photo.URL
		}
	}
	return it
}
