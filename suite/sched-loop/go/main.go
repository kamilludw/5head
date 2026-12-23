package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	slotsPerHour = 360
	flightDays   = 28
	// maxSold is the percentage of an hour that may be sold; the rest is for house content.
	maxSold = 95
	// maxCredit limits what a campaign held back by separation rules can catch up on.
	maxCredit = 300
	// categoryGap is the number of slots between two plays of one category.
	categoryGap    = 4
	house          = 0
	houseCreatives = 8

	allWeek  = 0b1111111
	weekdays = 0b0011111
	weekend  = 0b1100000
)

var (
	weekPatterns = []uint32{allWeek, allWeek, weekdays, weekend}
	dayparts     = []uint32{hours(0, 24), hours(6, 10), hours(11, 14), hours(16, 20), hours(7, 10) | hours(16, 19), hours(20, 24)}
)

type campaign struct {
	id                int
	category          int
	countries         []string
	avoidedVenue      string
	firstDay, lastDay int
	weekdays          uint32 // bit 0 is Monday
	hours             uint32 // bit h is the hour from h:00
	share             int
	spotSlots         int
	gap               int
	creatives         int
}

type booking struct {
	campaign *campaign
	credit   int
	readyAt  int // first slot at which it may play again
	plays    int
}

type play struct{ slot, campaign, creative int }

// hours returns bits for the hours from from until to.
func hours(from, to int) uint32 {
	return (1<<(to-from) - 1) << from
}

func drawCampaign(rng *lib.Rng, id int) campaign {
	category := rng.Below(lib.CategoryCount)
	countries := make([]string, 3)
	for k := range countries {
		countries[k] = lib.Countries[rng.Below(12)]
	}
	avoidedVenue := lib.Venues[rng.Below(16)]
	firstDay := rng.Below(flightDays)
	return campaign{
		id:           id,
		category:     category,
		countries:    countries,
		avoidedVenue: avoidedVenue,
		firstDay:     firstDay,
		lastDay:      firstDay + 6 + rng.Below(flightDays),
		weekdays:     weekPatterns[rng.Below(4)],
		hours:        dayparts[rng.Below(len(dayparts))],
		share:        4 + rng.Below(14),
		spotSlots:    1 + rng.Below(3),
		gap:          2 + rng.Below(8),
		creatives:    1 + rng.Below(4),
	}
}

func (c *campaign) mayRun(screen *lib.Screen, day int) bool {
	return slices.Contains(c.countries, screen.Country) &&
		c.avoidedVenue != screen.Venue &&
		screen.BlockedCategories>>c.category&1 == 0 &&
		c.firstDay <= day && day <= c.lastDay &&
		c.weekdays>>(day%7)&1 == 1
}

func (c *campaign) countOpenHours(screen *lib.Screen) int {
	count := 0
	for hour := screen.OpenHour; hour < screen.CloseHour; hour++ {
		count += int(c.hours >> hour & 1)
	}
	return count
}

func book(campaigns []campaign, screen *lib.Screen, day int) []*booking {
	open := hours(screen.OpenHour, screen.CloseHour)
	var sold [24]int
	var bookings []*booking
	for i := range campaigns {
		c := &campaigns[i]
		active := c.hours & open
		if active == 0 || !c.mayRun(screen, day) || !fits(&sold, active, c.share) {
			continue
		}
		for hour := range sold {
			if active>>hour&1 == 1 {
				sold[hour] += c.share
			}
		}
		bookings = append(bookings, &booking{campaign: c})
	}
	return bookings
}

func fits(sold *[24]int, active uint32, share int) bool {
	for hour, already := range sold {
		if active>>hour&1 == 1 && already+share > maxSold {
			return false
		}
	}
	return true
}

func nextDue(active []*booking, slot, end int, categoryReadyAt *[lib.CategoryCount]int) *booking {
	var best *booking
	for _, b := range active {
		if b.credit < 0 || best != nil && b.credit <= best.credit {
			continue
		}
		if slot+b.campaign.spotSlots > end || slot < b.readyAt || slot < categoryReadyAt[b.campaign.category] {
			continue
		}
		best = b
	}
	return best
}

func buildPlaylist(screen *lib.Screen, bookings []*booking) []play {
	var playlist []play
	var categoryReadyAt [lib.CategoryCount]int
	housePlays := 0
	for hour := screen.OpenHour; hour < screen.CloseHour; hour++ {
		var active []*booking
		for _, b := range bookings {
			if b.campaign.hours>>hour&1 == 1 {
				active = append(active, b)
			}
		}
		end := (hour + 1) * slotsPerHour
		for slot := hour * slotsPerHour; slot < end; {
			due := nextDue(active, slot, end, &categoryReadyAt)
			length := 1
			if due != nil {
				length = due.campaign.spotSlots
			}
			for _, b := range active {
				b.credit = min(b.credit+b.campaign.share*length, maxCredit)
			}
			if due == nil {
				playlist = append(playlist, play{slot, house, housePlays % houseCreatives})
				housePlays++
			} else {
				c := due.campaign
				playlist = append(playlist, play{slot, c.id, due.plays % c.creatives})
				due.plays++
				due.credit -= 100 * length
				due.readyAt = slot + length + c.gap
				categoryReadyAt[c.category] = slot + length + categoryGap
			}
			slot += length
		}
	}
	return playlist
}

func main() {
	pool := lib.MakePool(3_000, 2)
	campaignRng := lib.NewRng(11)
	campaigns := make([]campaign, 400)
	for i := range campaigns {
		campaigns[i] = drawCampaign(campaignRng, i+1)
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		day := 14 + rng.Below(14)
		soldHundredths := make([]int, len(campaigns)+1)
		playedSlots := make([]int, len(campaigns)+1)
		for range 150 {
			screen := &pool[rng.Below(len(pool))]
			bookings := book(campaigns, screen, day)
			for _, p := range buildPlaylist(screen, bookings) {
				hash.AddInt(p.slot)
				hash.AddInt(p.campaign)
				hash.AddInt(p.creative)
			}
			for _, b := range bookings {
				c := b.campaign
				soldHundredths[c.id] += c.share * c.countOpenHours(screen) * slotsPerHour
				playedSlots[c.id] += b.plays * c.spotSlots
			}
		}
		for _, c := range campaigns {
			hash.AddInt(soldHundredths[c.id])
			hash.AddInt(playedSlots[c.id])
		}
		return hash.Value()
	})
}
