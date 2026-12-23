package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	campaignCount = 30
	categories    = 6
	markets       = 12
	kinds         = 4
	groupCount    = markets * kinds
	centsPerUnit  = 10_000
	// frequency is how often each person sees the network in a week.
	frequency = 20

	// abroad is what people outside its home markets are worth to a campaign, against 1 at home.
	abroad = 0.25

	crowdingWeight      = 0.5
	concentrationWeight = 0.2
	missingWeight       = 6.0

	moves   = 320_000
	hottest = 30.0
	coldest = 0.05
	// hopeless bounds the exponent: Exp of less than this is as good as never.
	hopeless = -30.0

	none = -1
)

type group struct {
	market             int
	people             float64
	impressionsPerUnit float64
	comfortable        int // units that all campaigns can spend before they get in each other's way
	categoryCap        int // most units per category
}

type campaign struct {
	category    int
	budget      int
	marketLimit int                 // units it can spend in one market without a penalty
	values      [groupCount]float64 // value of a thousand people, by group
	minimums    [markets]int        // least units, by market
}

func makeGroups(pool []lib.Screen) []group {
	var totals [groupCount]struct{ screens, audience, floors int }
	for i := range pool {
		s := &pool[i]
		total := &totals[slices.Index(lib.Countries, s.Country)*kinds+slices.Index(lib.Venues, s.Venue)%kinds]
		total.screens++
		total.audience += s.WeeklyImpressions
		total.floors += s.FloorCents
	}
	groups := make([]group, groupCount)
	for g, total := range totals {
		price := total.floors / total.screens
		sellableCents := float64(total.audience*price) / 1000
		groups[g] = group{
			market:             g / kinds,
			people:             float64(total.audience) / frequency,
			impressionsPerUnit: centsPerUnit / float64(price) * 1000,
			comfortable:        int(sellableCents / 4 / centsPerUnit),
			categoryCap:        int(sellableCents * 12 / 100 / centsPerUnit),
		}
	}
	return groups
}

func drawCampaign(rng *lib.Rng) campaign {
	c := campaign{category: rng.Below(categories), budget: 40 + rng.Below(120)}
	c.marketLimit = c.budget / 4
	var kindValues [kinds]float64
	for kind := range kindValues {
		kindValues[kind] = 0.5 + rng.Float()
	}
	var marketValues [markets]float64
	for market := range marketValues {
		marketValues[market] = abroad
		if rng.Below(3) == 0 {
			marketValues[market] = 1
		}
	}
	for g := range c.values {
		c.values[g] = kindValues[g%kinds] * marketValues[g/kinds]
	}
	for range 3 {
		market := rng.Below(markets)
		c.minimums[market] = c.budget * (5 + rng.Below(10)) / 100
	}
	return c
}

func valueOf(valuePerThousand float64, group *group, units int) float64 {
	reached := group.people * (1 - lib.Exp(-(float64(units)*group.impressionsPerUnit)/group.people))
	return valuePerThousand * reached / 1000
}

func (g *group) crowding(units int) float64 {
	excess := float64(max(units-g.comfortable, 0))
	return float64(crowdingWeight * excess * excess)
}

func (c *campaign) marketPenalty(market, units int) float64 {
	excess := float64(max(units-c.marketLimit, 0))
	missing := float64(max(c.minimums[market]-units, 0))
	return float64(concentrationWeight*excess*excess) + float64(missingWeight*missing)
}

// plan holds units per campaign and group, with the totals that the limits and penalties need.
type plan struct {
	campaigns  []campaign
	groups     []group
	units      [campaignCount][groupCount]int
	spent      [campaignCount]int
	byGroup    [groupCount]int
	byCategory [categories][groupCount]int
	byMarket   [campaignCount][markets]int
}

func (p *plan) budgetLeft(c int) int {
	return p.campaigns[c].budget - p.spent[c]
}

func (p *plan) roomInCategory(c, g int) int {
	return p.groups[g].categoryCap - p.byCategory[p.campaigns[c].category][g]
}

// surplus returns the units beyond the campaign's minimum in the market; negative if some are missing.
func (p *plan) surplus(c, market int) int {
	return p.byMarket[c][market] - p.campaigns[c].minimums[market]
}

// gain returns what the score would gain from delta more units.
func (p *plan) gain(c, g, delta int) float64 {
	campaign, group := &p.campaigns[c], &p.groups[g]
	value := campaign.values[g]
	units := p.units[c][g]
	inGroup := p.byGroup[g]
	inMarket := p.byMarket[c][group.market]
	return valueOf(value, group, units+delta) -
		valueOf(value, group, units) -
		(group.crowding(inGroup+delta) - group.crowding(inGroup)) -
		(campaign.marketPenalty(group.market, inMarket+delta) - campaign.marketPenalty(group.market, inMarket))
}

func (p *plan) add(c, g, delta int) {
	p.units[c][g] += delta
	p.spent[c] += delta
	p.byGroup[g] += delta
	p.byCategory[p.campaigns[c].category][g] += delta
	p.byMarket[c][p.groups[g].market] += delta
}

func (p *plan) score() float64 {
	score := 0.0
	for c := range p.campaigns {
		campaign := &p.campaigns[c]
		for g := range p.groups {
			score += valueOf(campaign.values[g], &p.groups[g], p.units[c][g])
		}
		for market, units := range p.byMarket[c] {
			score -= campaign.marketPenalty(market, units)
		}
	}
	for g := range p.groups {
		score -= p.groups[g].crowding(p.byGroup[g])
	}
	return score
}

// bestGroup returns the group among those allowed where delta more units gain most, or none.
func (p *plan) bestGroup(c, delta int, isAllowed func(g int) bool) int {
	best, bestGain := none, 0.0
	for g := range p.groups {
		if !isAllowed(g) {
			continue
		}
		if gain := p.gain(c, g, delta); best == none || gain > bestGain {
			best, bestGain = g, gain
		}
	}
	return best
}

func (p *plan) anneal(rng *lib.Rng) (score float64, kept int) {
	cooling := lib.Exp(lib.Ln(coldest/hottest) / moves)
	score = p.score()
	temperature := hottest
	for range moves {
		temperature *= cooling
		c := rng.Below(campaignCount)
		a := rng.Below(groupCount)
		b := rng.Below(groupCount)
		units := 1 + rng.Below(4)
		kind := rng.Below(4)
		takes, adds := kind != 1, kind != 0
		if takes && p.units[c][a] < units || adds && p.roomInCategory(c, b) < units {
			continue
		}
		if takes && adds && a == b || !takes && p.budgetLeft(c) < units {
			continue
		}

		change := 0.0
		if takes {
			change += p.gain(c, a, -units)
			p.add(c, a, -units)
		}
		if adds {
			change += p.gain(c, b, units)
			p.add(c, b, units)
		}
		if change >= 0 || change/temperature > hopeless && rng.Float() < lib.Exp(change/temperature) {
			score += change
			kept++
			continue
		}
		if takes {
			p.add(c, a, units)
		}
		if adds {
			p.add(c, b, -units)
		}
	}
	return score, kept
}

// repair moves single units until every campaign has its minimums, or cannot; it returns how many it moved.
func (p *plan) repair() int {
	moved := 0
	for c := range p.campaigns {
		for market := range markets {
			for p.surplus(c, market) < 0 && p.moveInto(c, market) {
				moved++
			}
		}
	}
	return moved
}

// moveInto gives the campaign one more unit in the market; false if there is no room or nothing to spare.
func (p *plan) moveInto(c, market int) bool {
	to := p.bestGroup(c, 1, func(g int) bool {
		return p.groups[g].market == market && p.roomInCategory(c, g) > 0
	})
	if to == none {
		return false
	}
	if p.budgetLeft(c) == 0 {
		from := p.bestGroup(c, -1, func(g int) bool {
			other := p.groups[g].market
			return other != market && p.units[c][g] > 0 && p.surplus(c, other) > 0
		})
		if from == none {
			return false
		}
		p.add(c, from, -1)
	}
	p.add(c, to, 1)
	return true
}

func main() {
	groups := makeGroups(lib.MakePool(1_000, 7))

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		campaigns := make([]campaign, campaignCount)
		for c := range campaigns {
			campaigns[c] = drawCampaign(rng)
		}
		p := &plan{campaigns: campaigns, groups: groups}
		score, kept := p.anneal(rng)
		moved := p.repair()
		missing := 0
		for c := range campaigns {
			for market := range markets {
				missing += max(-p.surplus(c, market), 0)
			}
		}
		for _, row := range p.units {
			for _, units := range row {
				hash.AddInt(units)
			}
		}
		hash.AddFloat(score)
		hash.AddFloat(p.score())
		for _, n := range []int{kept, moved, missing} {
			hash.AddInt(n)
		}
		return hash.Value()
	})
}
