package main

import (
	"log"
	"slices"

	lib "fivehead/lib/go"
)

const (
	nights     = 8
	firstNight = 20_000
	joining    = 400
)

type field int

const (
	fieldName field = iota
	fieldCountry
	fieldCity
	fieldLat
	fieldLon
	fieldVenue
	fieldWidth
	fieldHeight
	fieldFloorCents
	fieldWeeklyImpressions
	fieldOpenHour
	fieldCloseHour
	fieldBlockedCategories
	fieldTags
)

// change holds values of the field's own type.
type change struct {
	field    field
	from, to any
}

type screenChange struct {
	code    string
	changes []change
}

type patch struct {
	removed []string
	added   []*lib.Screen
	changed []screenChange
}

func diffField[T comparable](changes *[]change, f field, from, to T) {
	if from != to {
		*changes = append(*changes, change{f, from, to})
	}
}

func diffScreen(before, after *lib.Screen) []change {
	var changes []change
	diffField(&changes, fieldName, before.Name, after.Name)
	diffField(&changes, fieldCountry, before.Country, after.Country)
	diffField(&changes, fieldCity, before.City, after.City)
	diffField(&changes, fieldLat, before.Lat, after.Lat)
	diffField(&changes, fieldLon, before.Lon, after.Lon)
	diffField(&changes, fieldVenue, before.Venue, after.Venue)
	diffField(&changes, fieldWidth, before.Width, after.Width)
	diffField(&changes, fieldHeight, before.Height, after.Height)
	diffField(&changes, fieldFloorCents, before.FloorCents, after.FloorCents)
	diffField(&changes, fieldWeeklyImpressions, before.WeeklyImpressions, after.WeeklyImpressions)
	diffField(&changes, fieldOpenHour, before.OpenHour, after.OpenHour)
	diffField(&changes, fieldCloseHour, before.CloseHour, after.CloseHour)
	diffField(&changes, fieldBlockedCategories, before.BlockedCategories, after.BlockedCategories)
	if !slices.Equal(before.Tags, after.Tags) {
		changes = append(changes, change{fieldTags, before.Tags, after.Tags})
	}
	return changes
}

func (c *change) applyTo(s *lib.Screen) {
	switch c.field {
	case fieldName:
		s.Name = c.to.(string)
	case fieldCountry:
		s.Country = c.to.(string)
	case fieldCity:
		s.City = c.to.(string)
	case fieldLat:
		s.Lat = c.to.(float64)
	case fieldLon:
		s.Lon = c.to.(float64)
	case fieldVenue:
		s.Venue = c.to.(string)
	case fieldWidth:
		s.Width = c.to.(int)
	case fieldHeight:
		s.Height = c.to.(int)
	case fieldFloorCents:
		s.FloorCents = c.to.(int)
	case fieldWeeklyImpressions:
		s.WeeklyImpressions = c.to.(int)
	case fieldOpenHour:
		s.OpenHour = c.to.(int)
	case fieldCloseHour:
		s.CloseHour = c.to.(int)
	case fieldBlockedCategories:
		s.BlockedCategories = c.to.(uint32)
	case fieldTags:
		s.Tags = c.to.([]string)
	}
}

func indexByCode(screens []*lib.Screen) map[string]*lib.Screen {
	index := make(map[string]*lib.Screen, len(screens))
	for _, s := range screens {
		index[s.Code] = s
	}
	return index
}

func diff(older, newer []*lib.Screen) patch {
	before, after := indexByCode(older), indexByCode(newer)
	var p patch
	for _, s := range older {
		if _, ok := after[s.Code]; !ok {
			p.removed = append(p.removed, s.Code)
		}
	}
	for _, s := range newer {
		old, ok := before[s.Code]
		if !ok {
			p.added = append(p.added, s)
			continue
		}
		if changes := diffScreen(old, s); len(changes) > 0 {
			p.changed = append(p.changed, screenChange{s.Code, changes})
		}
	}
	return p
}

func (p *patch) apply(older []*lib.Screen) []*lib.Screen {
	removed := make(map[string]struct{}, len(p.removed))
	for _, code := range p.removed {
		removed[code] = struct{}{}
	}
	changed := make(map[string][]change, len(p.changed))
	for _, c := range p.changed {
		changed[c.code] = c.changes
	}
	var result []*lib.Screen
	for _, s := range older {
		if _, ok := removed[s.Code]; ok {
			continue
		}
		changes, ok := changed[s.Code]
		if !ok {
			result = append(result, s)
			continue
		}
		updated := *s
		for i := range changes {
			changes[i].applyTo(&updated)
		}
		result = append(result, &updated)
	}
	return append(result, p.added...)
}

func prove(older, newer []*lib.Screen, p *patch) {
	result := p.apply(older)
	rest := diff(result, newer)
	if len(result) != len(newer) || len(rest.removed)+len(rest.added)+len(rest.changed) > 0 {
		log.Fatal("the patch does not lead to the new snapshot")
	}
}

// --- Snapshots

func edit(s *lib.Screen, rng *lib.Rng) {
	switch rng.Below(9) {
	case 0:
		s.FloorCents = 50 + rng.Below(1950)
	case 1:
		s.WeeklyImpressions = 500 + rng.Below(400_000)
	case 2:
		s.Name += " " + string("ABCD"[rng.Below(4)])
	case 3:
		s.Lat += float64((rng.Float() - 0.5) * 0.001)
		s.Lon += float64((rng.Float() - 0.5) * 0.001)
	case 4:
		s.Venue = lib.Venues[rng.Below(16)]
	case 5:
		s.Width, s.Height = s.Height, s.Width
	case 6:
		s.OpenHour = rng.Below(10)
		s.CloseHour = 20 + rng.Below(5)
	case 7:
		if len(s.Tags) > 2 {
			s.Tags = s.Tags[1:]
		} else {
			s.Tags = append(s.Tags, lib.Tags[rng.Below(32)])
		}
	case 8:
		s.BlockedCategories ^= 1 << rng.Below(24)
	}
}

func makeSnapshot(night int) []*lib.Screen {
	pool := lib.MakePool(firstNight+joining*(nights-1), 4)
	screens := make([]*lib.Screen, firstNight)
	for i := range screens {
		screens[i] = &pool[i]
	}
	for n := 1; n <= night; n++ {
		rng := lib.NewRng(uint32(100 + n))
		screens = slices.DeleteFunc(screens, func(*lib.Screen) bool { return rng.Below(50) == 0 })
		for _, s := range screens {
			if rng.Below(20) != 0 {
				continue
			}
			for range 1 + rng.Below(3) {
				edit(s, rng)
			}
		}
		known := firstNight + joining*(n-1)
		for i := known; i < known+joining; i++ {
			screens = append(screens, &pool[i])
		}
	}
	rng := lib.NewRng(uint32(200 + night))
	for i := len(screens) - 1; i > 0; i-- {
		j := rng.Below(i + 1)
		screens[i], screens[j] = screens[j], screens[i]
	}
	return screens
}

// --- Hashing

func hashValue(hash *lib.Hash, value any) {
	switch v := value.(type) {
	case string:
		hash.AddString(v)
	case float64:
		hash.AddFloat(v)
	case int:
		hash.AddFloat(float64(v))
	case uint32:
		hash.AddFloat(float64(v))
	case []string:
		hash.AddInt(len(v))
		for _, tag := range v {
			hash.AddString(tag)
		}
	}
}

func hashPatch(p *patch) uint32 {
	hash := lib.NewHash()
	hash.AddInt(len(p.removed))
	for _, code := range p.removed {
		hash.AddString(code)
	}
	hash.AddInt(len(p.added))
	for _, s := range p.added {
		hash.AddString(s.Code)
	}
	hash.AddInt(len(p.changed))
	for _, screen := range p.changed {
		hash.AddString(screen.code)
		for _, c := range screen.changes {
			hash.AddInt(int(c.field))
			hashValue(hash, c.from)
			hashValue(hash, c.to)
		}
	}
	return hash.Value()
}

func main() {
	var snapshots [nights][]*lib.Screen
	for night := range snapshots {
		snapshots[night] = makeSnapshot(night)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		night := rng.Below(nights)
		older := snapshots[night]
		newer := snapshots[(night+1+rng.Below(nights-1))%nights]
		p := diff(older, newer)
		prove(older, newer, &p)
		return hashPatch(&p)
	})
}
