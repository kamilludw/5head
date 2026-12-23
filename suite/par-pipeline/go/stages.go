package main

import (
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

var (
	advertisers = []string{"Burger Barn", "City Theatre", "Fjord Water", "Lumen Energy", "Nordic Air", "Oak Bank", "Pixel Phones", "Swift Parcels", "Tiger Cola", "Vela Optics"}
	dayparts    = []string{"night", "morning", "day", "evening"}
)

type rejects struct{ unreadable, forged, unknown int }

func (r *rejects) add(more rejects) {
	r.unreadable += more.unreadable
	r.forged += more.forged
	r.unknown += more.unknown
}

type batch[T any] struct {
	plays []T
	rejects
}

type play struct {
	id               int
	time             int
	screen, campaign string
	shownMs          int
	isOK             bool
	signature        string
}

type enrichedPlay struct {
	id                      int
	time                    int
	screen, campaign        string
	advertiser              string
	country, venue, daypart string
	isQualified             bool
	impressions             int
	revenueCents            int
}

func parseBlock(text string, block int) batch[play] {
	var b batch[play]
	n := 0
	for line := range strings.SplitSeq(text, "\n") {
		if p, ok := parsePlay(line, block*blockLines+n); ok {
			b.plays = append(b.plays, p)
		} else {
			b.unreadable++
		}
		n++
	}
	return b
}

func parsePlay(line string, id int) (play, bool) {
	fields := strings.Split(line, "|")
	if len(fields) != 6 {
		return play{}, false
	}
	time, timeErr := strconv.ParseUint(fields[0], 10, 32)
	shownMs, shownErr := strconv.ParseUint(fields[3], 10, 32)
	status, signature := fields[4], fields[5]
	if timeErr != nil || shownErr != nil || status != "ok" && status != "failed" || len(signature) != 8 {
		return play{}, false
	}
	return play{
		id:        id,
		time:      int(time),
		screen:    fields[1],
		campaign:  fields[2],
		shownMs:   int(shownMs),
		isOK:      status == "ok",
		signature: signature,
	}, true
}

type screenEntry struct {
	screen *lib.Screen
	hourly []int32
}

type campaign struct {
	advertiser           string
	cpmCents, minShownMs int
}

// tables is what plays are looked up in.
type tables struct {
	screens   map[string]screenEntry
	campaigns map[string]campaign
}

func newTables(screens []lib.Screen) *tables {
	t := &tables{map[string]screenEntry{}, map[string]campaign{}}
	for i := range screens {
		t.screens[screens[i].Code] = screenEntry{&screens[i], lib.HourlyImpressions(&screens[i])}
	}
	rng := lib.NewRng(2)
	for n := range campaignCount {
		t.campaigns[campaignName(n)] = campaign{
			advertiser: advertisers[rng.Below(len(advertisers))],
			cpmCents:   200 + rng.Below(1800),
			minShownMs: 2000 + rng.Below(6000),
		}
	}
	return t
}

func (t *tables) enrich(b batch[play]) batch[enrichedPlay] {
	enriched := batch[enrichedPlay]{rejects: b.rejects}
	for _, p := range b.plays {
		if formatSignature(sign(p.screen, p.campaign, p.time, p.shownMs)) != p.signature {
			enriched.forged++
			continue
		}
		at, screenOK := t.screens[p.screen]
		terms, campaignOK := t.campaigns[p.campaign]
		if !screenOK || !campaignOK {
			enriched.unknown++
			continue
		}
		// 1970 began on a Thursday; the week of the table begins on Monday.
		hour := (p.time/3600 + 72) % 168
		e := enrichedPlay{
			id:          p.id,
			time:        p.time,
			screen:      p.screen,
			campaign:    p.campaign,
			advertiser:  terms.advertiser,
			country:     at.screen.Country,
			venue:       at.screen.Venue,
			daypart:     dayparts[hour%24/6],
			isQualified: p.isOK && p.shownMs >= terms.minShownMs,
			impressions: int(at.hourly[hour]) * p.shownMs / 60_000,
		}
		if e.isQualified {
			e.revenueCents = e.impressions * terms.cpmCents / 1000
		}
		enriched.plays = append(enriched.plays, e)
	}
	return enriched
}

type placeTotals struct{ plays, qualified, impressions, revenueCents int }

type lastPlay struct {
	time, id int
	screen   string
}

type campaignTotals struct {
	advertiser          string
	plays, revenueCents int
	screens             map[string]struct{}
	last                lastPlay
}

type totals struct {
	rejects
	places    map[string]*placeTotals
	campaigns map[string]*campaignTotals
}

func newTotals() *totals {
	return &totals{places: map[string]*placeTotals{}, campaigns: map[string]*campaignTotals{}}
}

func (t *totals) add(b batch[enrichedPlay]) {
	t.rejects.add(b.rejects)
	for _, p := range b.plays {
		key := p.country + "/" + p.venue + "/" + p.daypart
		place, ok := t.places[key]
		if !ok {
			place = &placeTotals{}
			t.places[key] = place
		}
		place.plays++
		if p.isQualified {
			place.qualified++
		}
		place.impressions += p.impressions
		place.revenueCents += p.revenueCents

		c, ok := t.campaigns[p.campaign]
		if !ok {
			c = &campaignTotals{advertiser: p.advertiser, screens: map[string]struct{}{}}
			t.campaigns[p.campaign] = c
		}
		c.plays++
		c.revenueCents += p.revenueCents
		c.screens[p.screen] = struct{}{}
		if p.time > c.last.time || p.time == c.last.time && p.id > c.last.id {
			c.last = lastPlay{p.time, p.id, p.screen}
		}
	}
}
