package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	screenCount = 3000
	dayCount    = 42
	hourCount   = dayCount * 24
	week        = 168
	eventCount  = 3000
)

type daypart struct{ from, to int }

var (
	// Bit 0 is Monday.
	weekdayMasks = []int{0b1111111, 0b1111111, 0b0011111, 0b1100000}
	dayparts     = []daypart{{6, 10}, {10, 16}, {16, 20}, {20, 24}, {6, 20}, {0, 24}}
)

type request struct {
	screens []int
	days    []int
	daypart daypart
	share   uint8
}

type conflict struct{ screen, hour int }

type availability struct {
	lowestFree      uint8
	freeImpressions int
	freeScreens     int
}

type inventory struct {
	pool      []lib.Screen
	expected  []int32 // impressions, one row of a week per screen
	byCountry [][]int
}

func newInventory() *inventory {
	inv := &inventory{pool: lib.MakePool(screenCount, 5), byCountry: make([][]int, len(lib.Countries))}
	for i := range inv.pool {
		s := &inv.pool[i]
		inv.expected = append(inv.expected, lib.HourlyImpressions(s)...)
		country := slices.Index(lib.Countries, s.Country)
		inv.byCountry[country] = append(inv.byCountry[country], i)
	}
	return inv
}

// openHours returns the hours of the daypart in which the screen is open. If there are none, from equals to.
func (inv *inventory) openHours(screen int, part daypart) (from, to int) {
	s := &inv.pool[screen]
	from = max(part.from, s.OpenHour)
	return from, max(from, min(part.to, s.CloseHour))
}

func (inv *inventory) drawRequest(rng *lib.Rng) request {
	candidates := inv.byCountry[rng.Below(12)]
	count := min(20+rng.Below(100), len(candidates))
	first := rng.Below(len(candidates) - count + 1)
	firstDay := rng.Below(dayCount)
	lastDay := firstDay + rng.Below(min(28, dayCount-firstDay))
	weekdays := weekdayMasks[rng.Below(4)]
	var days []int
	for day := firstDay; day <= lastDay; day++ {
		if weekdays>>(day%7)&1 == 1 {
			days = append(days, day)
		}
	}
	return request{
		screens: candidates[first : first+count],
		days:    days,
		daypart: dayparts[rng.Below(6)],
		share:   uint8(5 * (1 + rng.Below(8))),
	}
}

type calendar struct {
	inventory *inventory
	free      []uint8 // percent, one row of hourCount per screen
}

func newCalendar(inv *inventory) *calendar {
	return &calendar{inv, slices.Repeat([]uint8{100}, screenCount*hourCount)}
}

// hold is all or nothing: it returns what is in the way, if anything.
func (c *calendar) hold(r *request) *conflict {
	if conflict := c.findConflict(r); conflict != nil {
		return conflict
	}
	c.change(r, -r.share)
	return nil
}

func (c *calendar) release(r *request) { c.change(r, r.share) }

func (c *calendar) query(r *request) availability {
	result := availability{lowestFree: 100}
	weighted := 0
	for _, screen := range r.screens {
		from, to := c.inventory.openHours(screen, r.daypart)
		lowest := uint8(100)
		for _, day := range r.days {
			row := screen*hourCount + day*24
			weekRow := screen*week + day%7*24
			expected := c.inventory.expected[weekRow+from : weekRow+to]
			for i, share := range c.free[row+from : row+to] {
				lowest = min(lowest, share)
				weighted += int(expected[i]) * int(share)
			}
		}
		result.lowestFree = min(result.lowestFree, lowest)
		if lowest >= r.share {
			result.freeScreens++
		}
	}
	result.freeImpressions = weighted / 100
	return result
}

func (c *calendar) freeByScreen() []int {
	sums := make([]int, 0, screenCount)
	for row := range slices.Chunk(c.free, hourCount) {
		sum := 0
		for _, share := range row {
			sum += int(share)
		}
		sums = append(sums, sum)
	}
	return sums
}

func (c *calendar) findConflict(r *request) *conflict {
	for _, screen := range r.screens {
		from, to := c.inventory.openHours(screen, r.daypart)
		for _, day := range r.days {
			row := screen*hourCount + day*24
			for i, share := range c.free[row+from : row+to] {
				if share < r.share {
					return &conflict{screen, day*24 + from + i}
				}
			}
		}
	}
	return nil
}

// change adds difference modulo 256, so that it can also subtract.
func (c *calendar) change(r *request, difference uint8) {
	for _, screen := range r.screens {
		from, to := c.inventory.openHours(screen, r.daypart)
		for _, day := range r.days {
			row := screen*hourCount + day*24
			hours := c.free[row+from : row+to]
			for i := range hours {
				hours[i] += difference
			}
		}
	}
}

func main() {
	inv := newInventory()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		calendar := newCalendar(inv)
		var holds []request
		for range eventCount {
			event := rng.Below(10)
			switch {
			case event < 5:
				r := inv.drawRequest(rng)
				if conflict := calendar.hold(&r); conflict != nil {
					hash.Add(1)
					hash.AddInt(conflict.screen)
					hash.AddInt(conflict.hour)
				} else {
					holds = append(holds, r)
					hash.Add(0)
				}
			case event < 7:
				if len(holds) == 0 {
					continue
				}
				at := rng.Below(len(holds))
				calendar.release(&holds[at])
				holds[at] = holds[len(holds)-1]
				holds = holds[:len(holds)-1]
				hash.AddInt(at)
			default:
				r := inv.drawRequest(rng)
				answer := calendar.query(&r)
				hash.AddInt(int(answer.lowestFree))
				hash.AddInt(answer.freeImpressions)
				hash.AddInt(answer.freeImpressions >> 32)
				hash.AddInt(answer.freeScreens)
			}
		}
		hash.AddInt(len(holds))
		for _, free := range calendar.freeByScreen() {
			hash.AddInt(free)
		}
		return hash.Value()
	})
}
