package main

import (
	"cmp"
	"maps"
	"slices"

	lib "fivehead/lib/go"
)

const (
	requestsPerDay = 60_000
	secondsPerDay  = 86_400
	pacingInterval = 900
	// A pacing rate is out of this many.
	fullRate = 1000
	// How many plays on a screen keep a competitor away.
	separation = 3
)

// site is a screen with what to expect in each hour of the week.
type site struct {
	screen *lib.Screen
	hourly []int32
}

type request struct {
	second, hour int
	screen       *lib.Screen
	audience     int
}

type rule interface{ matches(r *request) bool }

type (
	allOf  []rule
	anyOf  []rule
	not    struct{ rule rule }
	hasTag string
	// hours excludes to; the span may run past midnight.
	hours       struct{ from, to int }
	portrait    struct{}
	minAudience int
)

func (rules allOf) matches(r *request) bool {
	for _, part := range rules {
		if !part.matches(r) {
			return false
		}
	}
	return true
}

func (rules anyOf) matches(r *request) bool {
	for _, part := range rules {
		if part.matches(r) {
			return true
		}
	}
	return false
}

func (n not) matches(r *request) bool { return !n.rule.matches(r) }

func (tag hasTag) matches(r *request) bool { return slices.Contains(r.screen.Tags, string(tag)) }

func (h hours) matches(r *request) bool {
	if h.from < h.to {
		return r.hour >= h.from && r.hour < h.to
	}
	return r.hour >= h.from || r.hour < h.to
}

func (portrait) matches(r *request) bool { return r.screen.Height > r.screen.Width }

func (audience minAudience) matches(r *request) bool { return r.audience >= int(audience) }

type campaign struct {
	id           int
	advertiser   int
	category     int
	bidCents     int
	peakBoost    int // percent added to the bid in peak hours
	budget       int
	capPerScreen int // plays a day
	weekdays     int // bit d is set if the campaign runs on weekday d
	countries    []string
	venues       []string
	rule         rule
}

func isPeak(hour int) bool { return hour >= 7 && hour < 9 || hour >= 16 && hour < 19 }

func (c *campaign) bidAt(hour int) int {
	if isPeak(hour) {
		return c.bidCents * (100 + c.peakBoost) / 100
	}
	return c.bidCents
}

type rejection int

const (
	blocked rejection = iota
	targeting
	belowFloor
	overBudget
	paced
	capped
	tooClose
	rejectionCount
	accepted rejection = -1
)

type play struct {
	hour     int
	screen   *lib.Screen
	campaign *campaign
	audience int
	cost     int
}

// flight is one campaign's day.
type flight struct {
	campaign   *campaign
	rate       int
	plays      int
	audience   int
	spent      int
	rejections [rejectionCount]int
}

func (f *flight) canAfford(cost int) bool { return f.spent+cost <= f.campaign.budget }

func (f *flight) record(p play) {
	f.plays++
	f.audience += p.audience
	f.spent += p.cost
}

// screenHistory is what has played on one screen today.
type screenHistory struct {
	playsByCampaign map[int]int
	recent          []*campaign // latest first
}

func (h *screenHistory) isSeparate(c *campaign) bool {
	for ago, played := range h.recent {
		if played.category == c.category && (played.advertiser != c.advertiser || ago == 0) {
			return false
		}
	}
	return true
}

func (h *screenHistory) record(c *campaign) {
	h.playsByCampaign[c.id]++
	h.recent = slices.Insert(h.recent, 0, c)
	if len(h.recent) > separation {
		h.recent = h.recent[:separation]
	}
}

// targetingIndex finds the campaigns that target a country and venue, as positions in the campaign list.
type targetingIndex map[string]map[string][]int

func newTargetingIndex(campaigns []campaign, weekday int) targetingIndex {
	index := targetingIndex{}
	for position, c := range campaigns {
		if c.weekdays>>weekday&1 == 0 {
			continue
		}
		for _, country := range c.countries {
			byVenue, ok := index[country]
			if !ok {
				byVenue = map[string][]int{}
				index[country] = byVenue
			}
			for _, venue := range c.venues {
				byVenue[venue] = append(byVenue[venue], position)
			}
		}
	}
	return index
}

func (index targetingIndex) find(s *lib.Screen) []int { return index[s.Country][s.Venue] }

// pacer holds back campaigns that spend faster than the day passes.
type pacer struct {
	rng        *lib.Rng
	nextReview int
}

func (p *pacer) admits(f *flight) bool { return p.rng.Below(fullRate) < f.rate }

func (p *pacer) review(second int, flights []flight) {
	for ; second >= p.nextReview; p.nextReview += pacingInterval {
		for i := range flights {
			f := &flights[i]
			if f.spent*secondsPerDay > f.campaign.budget*p.nextReview {
				f.rate = max(10, f.rate*8/10)
			} else {
				f.rate = min(fullRate, f.rate*11/10+1)
			}
		}
	}
}

type bid struct {
	flight *flight
	cents  int
}

// runAuction returns the winner and the CPM it pays, or nil without bids.
func runAuction(bids []bid, floorCents int) (winner *flight, priceCents int) {
	var best bid
	runnerUpCents := 0
	for _, b := range bids {
		// Bids come in id order, so the lower id keeps a tie.
		if best.flight == nil || b.cents > best.cents {
			runnerUpCents = best.cents
			best = b
		} else {
			runnerUpCents = max(runnerUpCents, b.cents)
		}
	}
	return best.flight, min(best.cents, max(floorCents, runnerUpCents+1))
}

type adServer struct {
	flights   []flight
	index     targetingIndex
	pacer     pacer
	histories []screenHistory
}

func newAdServer(campaigns []campaign, screens, weekday int, seed uint32) *adServer {
	s := &adServer{
		flights:   make([]flight, len(campaigns)),
		index:     newTargetingIndex(campaigns, weekday),
		pacer:     pacer{lib.NewRng(seed), pacingInterval},
		histories: make([]screenHistory, screens),
	}
	for i := range campaigns {
		s.flights[i] = flight{campaign: &campaigns[i], rate: fullRate}
	}
	for i := range s.histories {
		s.histories[i].playsByCampaign = map[int]int{}
	}
	return s
}

// serve sells one slot, and reports whether anybody bought it. Requests must arrive in order of time.
func (s *adServer) serve(r *request) (play, bool) {
	history := &s.histories[r.screen.ID-1]
	s.pacer.review(r.second, s.flights)

	var bids []bid
	for _, position := range s.index.find(r.screen) {
		f := &s.flights[position]
		cents := f.campaign.bidAt(r.hour)
		if reason := s.findRejection(f, cents, r, history); reason == accepted {
			bids = append(bids, bid{f, cents})
		} else {
			f.rejections[reason]++
		}
	}
	winner, priceCents := runAuction(bids, r.screen.FloorCents)
	if winner == nil {
		return play{}, false
	}

	p := play{r.hour, r.screen, winner.campaign, r.audience, priceCents * r.audience}
	winner.record(p)
	history.record(winner.campaign)
	return p, true
}

func (s *adServer) findRejection(f *flight, bidCents int, r *request, history *screenHistory) rejection {
	c := f.campaign
	switch {
	case r.screen.BlockedCategories>>c.category&1 == 1:
		return blocked
	case !c.rule.matches(r):
		return targeting
	case bidCents < r.screen.FloorCents:
		return belowFloor
	case !f.canAfford(bidCents * r.audience):
		return overBudget
	case !s.pacer.admits(f):
		return paced
	case history.playsByCampaign[c.id] >= c.capPerScreen:
		return capped
	case !history.isSeparate(c):
		return tooClose
	default:
		return accepted
	}
}

type hourLine struct{ requests, plays int }

type countryLine struct {
	country                string
	plays, audience, spent int
}

type advertiserLine struct {
	advertiser, plays, spent int
	screens                  map[int]bool
}

type report struct {
	closed, unsold int
	hours          []hourLine
	countries      []*countryLine
	advertisers    []*advertiserLine
	flights        []flight
}

func simulateDay(sites []site, campaigns []campaign, day int) report {
	weekday := day % 7
	rng := lib.NewRng(uint32(day))
	server := newAdServer(campaigns, len(sites), weekday, uint32(day+1000))
	hours := make([]hourLine, 24)
	var log []play
	closed := 0
	for n := range requestsPerDay {
		second := n * secondsPerDay / requestsPerDay
		hour := second / 3600
		target := &sites[rng.Below(len(sites))]
		if hour < target.screen.OpenHour || hour >= target.screen.CloseHour {
			closed++
			continue
		}
		hours[hour].requests++
		audience := 1 + int(target.hourly[weekday*24+hour])/60
		if p, ok := server.serve(&request{second, hour, target.screen, audience}); ok {
			log = append(log, p)
		}
	}
	return summarise(log, server.flights, hours, closed)
}

func summarise(log []play, flights []flight, hours []hourLine, closed int) report {
	countries := map[string]*countryLine{}
	advertisers := map[int]*advertiserLine{}
	for _, p := range log {
		hours[p.hour].plays++

		country, ok := countries[p.screen.Country]
		if !ok {
			country = &countryLine{country: p.screen.Country}
			countries[p.screen.Country] = country
		}
		country.plays++
		country.audience += p.audience
		country.spent += p.cost

		advertiser, ok := advertisers[p.campaign.advertiser]
		if !ok {
			advertiser = &advertiserLine{advertiser: p.campaign.advertiser, screens: map[int]bool{}}
			advertisers[p.campaign.advertiser] = advertiser
		}
		advertiser.plays++
		advertiser.spent += p.cost
		advertiser.screens[p.screen.ID] = true
	}
	return report{
		closed: closed,
		unsold: requestsPerDay - closed - len(log),
		hours:  hours,
		countries: slices.SortedFunc(maps.Values(countries), func(a, b *countryLine) int {
			return cmp.Compare(a.country, b.country)
		}),
		advertisers: slices.SortedFunc(maps.Values(advertisers), func(a, b *advertiserLine) int {
			return cmp.Or(cmp.Compare(b.spent, a.spent), cmp.Compare(a.advertiser, b.advertiser))
		}),
		flights: slices.SortedFunc(slices.Values(flights), func(a, b flight) int {
			return cmp.Or(cmp.Compare(b.spent, a.spent), cmp.Compare(a.campaign.id, b.campaign.id))
		}),
	}
}

func ratio(part, whole int) float64 {
	if whole == 0 {
		return 0
	}
	return float64(part) / float64(whole)
}

func (r *report) hash(hash *lib.Hash) {
	hash.AddInt(r.closed)
	hash.AddInt(r.unsold)
	for _, h := range r.hours {
		hash.AddInt(h.requests)
		hash.AddInt(h.plays)
		hash.AddFloat(ratio(h.plays, h.requests))
	}
	for _, c := range r.countries {
		hash.AddString(c.country)
		hash.AddInt(c.plays)
		hash.AddInt(c.audience)
		hash.AddInt(c.spent)
	}
	for _, a := range r.advertisers {
		hash.AddInt(a.advertiser)
		hash.AddInt(a.plays)
		hash.AddInt(a.spent)
		hash.AddInt(len(a.screens))
	}
	for i := range r.flights {
		f := &r.flights[i]
		hash.AddInt(f.campaign.id)
		hash.AddInt(f.plays)
		hash.AddInt(f.audience)
		hash.AddInt(f.spent)
		hash.AddFloat(ratio(f.spent, f.campaign.budget))
		hash.AddFloat(ratio(f.spent, f.audience))
		for _, count := range f.rejections {
			hash.AddInt(count)
		}
	}
}

func drawTag(rng *lib.Rng) rule { return hasTag(lib.Tags[rng.Below(32)]) }

func drawRule(rng *lib.Rng) rule {
	var rules allOf
	if rng.Below(2) == 0 {
		from := rng.Below(24)
		rules = append(rules, hours{from, (from + 6 + rng.Below(12)) % 24})
	}
	if rng.Below(3) == 0 {
		tags := make(anyOf, 4+rng.Below(8))
		for i := range tags {
			tags[i] = drawTag(rng)
		}
		rules = append(rules, tags)
	}
	if rng.Below(3) == 0 {
		rules = append(rules, not{drawTag(rng)})
	}
	if rng.Below(4) == 0 {
		rules = append(rules, portrait{})
	}
	if rng.Below(3) == 0 {
		rules = append(rules, minAudience(rng.Below(12)))
	}
	return rules
}

func drawCampaign(rng *lib.Rng, id int) campaign {
	c := campaign{id: id, advertiser: 1 + rng.Below(120)}
	c.category = c.advertiser % 24
	c.bidCents = 200 + rng.Below(2300)
	c.peakBoost = rng.Below(50)
	c.budget = (20 + rng.Below(200)) * 50_000
	c.capPerScreen = 1 + rng.Below(6)
	c.weekdays = 1 + rng.Below(127)
	for _, country := range lib.Countries {
		if rng.Below(4) == 0 {
			c.countries = append(c.countries, country)
		}
	}
	for _, venue := range lib.Venues {
		if rng.Below(3) == 0 {
			c.venues = append(c.venues, venue)
		}
	}
	c.rule = drawRule(rng)
	return c
}

func main() {
	pool := lib.MakePool(2_000, 5)
	sites := make([]site, len(pool))
	for i := range pool {
		sites[i] = site{&pool[i], lib.HourlyImpressions(&pool[i])}
	}
	campaignRng := lib.NewRng(5)
	campaigns := make([]campaign, 500)
	for i := range campaigns {
		campaigns[i] = drawCampaign(campaignRng, i+1)
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		report := simulateDay(sites, campaigns, i)
		report.hash(hash)
		return hash.Value()
	})
}
