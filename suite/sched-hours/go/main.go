package main

import (
	"cmp"
	"slices"

	lib "fivehead/lib/go"
)

const (
	screenCount   = 12_000
	campaignCount = 60
	windowDays    = 21
	// daysBeforeChange is from the start of the window to the Sunday of the change.
	daysBeforeChange = 13
	minutesPerDay    = 1440
	quarter          = 15
	march            = 3
	october          = 10
)

// interval is in minutes, without the last. Whether they are local or UTC depends on where it is used.
type interval struct{ from, to int }

type zone struct {
	offset        int
	hasSummerTime bool
}

var zones = [6]zone{{-60, true}, {0, true}, {60, true}, {120, true}, {0, false}, {180, false}}

// daysFromCivil returns the day number of a date. Years start in March here, which puts the leap day last.
func daysFromCivil(year, month, day int) int {
	if month <= 2 {
		year--
	}
	monthsSinceMarch := (month + 9) % 12
	leapDays := year/4 - year/100 + year/400
	return 365*year + leapDays + (153*monthsSinceMarch+2)/5 + day - 1 - 719_468
}

// lastSunday is for a month with 31 days.
func lastSunday(year, month int) int {
	last := daysFromCivil(year, month, 31)
	// 1970-01-01 was a Thursday.
	return last - (last+4)%7
}

// summerTime returns when summer time is in force in a year, in UTC.
func summerTime(year int) interval {
	return interval{lastSunday(year, march)*minutesPerDay + 60, lastSunday(year, october)*minutesPerDay + 60}
}

func (z zone) toUTC(local int, summer interval) int {
	standard := local - z.offset
	if !z.hasSummerTime {
		return standard
	}
	ahead := standard - 60
	if ahead >= summer.from && ahead < summer.to {
		return ahead
	}
	// Neither reading is right for a minute that the clocks skip.
	if standard >= summer.from && standard < summer.to {
		return summer.from
	}
	return standard
}

// normalise sorts the intervals and joins those that overlap or touch.
func normalise(intervals []interval) []interval {
	slices.SortFunc(intervals, func(a, b interval) int {
		return cmp.Or(cmp.Compare(a.from, b.from), cmp.Compare(a.to, b.to))
	})
	var joined []interval
	for _, next := range intervals {
		if last := len(joined) - 1; last >= 0 && next.from <= joined[last].to {
			joined[last].to = max(joined[last].to, next.to)
		} else {
			joined = append(joined, next)
		}
	}
	return joined
}

func (z zone) toUTCIntervals(locals []interval, summer interval) []interval {
	var intervals []interval
	for _, local := range locals {
		from, to := z.toUTC(local.from, summer), z.toUTC(local.to, summer)
		if from < to {
			intervals = append(intervals, interval{from, to})
		}
	}
	return normalise(intervals)
}

func subtract(intervals, holes []interval) []interval {
	var rest []interval
	h := 0
	for _, whole := range intervals {
		start := whole.from
		for h < len(holes) && holes[h].to <= start {
			h++
		}
		for k := h; k < len(holes) && holes[k].from < whole.to; k++ {
			if start < holes[k].from {
				rest = append(rest, interval{start, holes[k].from})
			}
			start = holes[k].to
		}
		if start < whole.to {
			rest = append(rest, interval{start, whole.to})
		}
	}
	return rest
}

func intersect(as, bs []interval) []interval {
	var common []interval
	a, b := 0, 0
	for a < len(as) && b < len(bs) {
		from := max(as[a].from, bs[b].from)
		to := min(as[a].to, bs[b].to)
		if from < to {
			common = append(common, interval{from, to})
		}
		if as[a].to < bs[b].to {
			a++
		} else {
			b++
		}
	}
	return common
}

// onDay moves minutes of the day to a day.
func (v interval) onDay(day int) interval {
	return interval{day*minutesPerDay + v.from, day*minutesPerDay + v.to}
}

type screen struct {
	zone int
	// hours are per weekday, Monday first, in local minutes of the day; they may end after midnight.
	hours [7][]interval
}

func drawScreen(rng *lib.Rng) screen {
	s := screen{zone: rng.Below(len(zones))}
	style := rng.Below(5)
	for weekday := range s.hours {
		if style == 0 {
			s.hours[weekday] = []interval{{0, minutesPerDay}}
			continue
		}
		if rng.Below(8) == 0 {
			continue
		}
		from := quarter * (20 + rng.Below(24))
		to := quarter * (72 + rng.Below(36))
		if style != 4 {
			s.hours[weekday] = []interval{{from, to}}
			continue
		}
		lunch := quarter * (48 + rng.Below(8))
		back := lunch + quarter*(1+rng.Below(6))
		s.hours[weekday] = []interval{{from, lunch}, {back, to}}
	}
	return s
}

type campaign struct {
	firstDay, endDay int  // without endDay
	weekdays         uint // bit 0 is Monday
	dayparts         []interval
	step, offset     int // it runs on every step-th screen, from offset on
}

func drawCampaign(rng *lib.Rng, windowStart int) campaign {
	first := rng.Below(14)
	days := 1 + rng.Below(windowDays-first)
	c := campaign{firstDay: windowStart + first, endDay: windowStart + first + days}
	c.weekdays = uint(1 + rng.Below(127))
	c.dayparts = make([]interval, 1+rng.Below(2))
	for n := range c.dayparts {
		from := quarter * rng.Below(96)
		c.dayparts[n] = interval{from, from + quarter*(4+rng.Below(48))}
	}
	c.step = 3 + rng.Below(8)
	c.offset = rng.Below(c.step)
	return c
}

// planDayparts returns when the campaign may run, in UTC, for each zone.
func (c *campaign) planDayparts(windowStart int, summer interval) [len(zones)][]interval {
	var locals []interval
	for day := c.firstDay; day < c.endDay; day++ {
		if c.weekdays>>((day-windowStart)%7)&1 == 0 {
			continue
		}
		for _, daypart := range c.dayparts {
			locals = append(locals, daypart.onDay(day))
		}
	}
	var planned [len(zones)][]interval
	for z := range zones {
		planned[z] = zones[z].toUTCIntervals(locals, summer)
	}
	return planned
}

// drawExceptions returns local times at which the screen is closed although its opening hours say otherwise.
func drawExceptions(rng *lib.Rng, windowStart int) []interval {
	exceptions := make([]interval, rng.Below(4))
	for n := range exceptions {
		day := windowStart + rng.Below(windowDays)
		if rng.Below(3) == 0 {
			exceptions[n] = interval{0, minutesPerDay * (1 + rng.Below(3))}.onDay(day)
			continue
		}
		from := quarter * rng.Below(96)
		exceptions[n] = interval{from, from + quarter*(1+rng.Below(32))}.onDay(day)
	}
	return exceptions
}

func (s *screen) availability(exceptions []interval, windowStart int, summer interval) []interval {
	z := zones[s.zone]
	var locals []interval
	for d := range windowDays {
		for _, period := range s.hours[d%7] {
			locals = append(locals, period.onDay(windowStart+d))
		}
	}
	return subtract(z.toUTCIntervals(locals, summer), z.toUTCIntervals(exceptions, summer))
}

func main() {
	setup := lib.NewRng(1)
	screens := make([]screen, screenCount)
	for s := range screens {
		screens[s] = drawScreen(setup)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		year := 2026 + rng.Below(20)
		month := march
		if rng.Below(2) != 0 {
			month = october
		}
		windowStart := lastSunday(year, month) - daysBeforeChange
		summer := summerTime(year)
		campaigns := make([]campaign, campaignCount)
		for c := range campaigns {
			campaigns[c] = drawCampaign(rng, windowStart)
		}
		dayparts := make([][len(zones)][]interval, campaignCount)
		for c := range campaigns {
			dayparts[c] = campaigns[c].planDayparts(windowStart, summer)
		}

		hash := lib.NewHash()
		totals := make([]int, campaignCount)
		for s := range screens {
			available := screens[s].availability(drawExceptions(rng, windowStart), windowStart, summer)
			for _, v := range available {
				hash.AddInt(v.from)
				hash.AddInt(v.to)
			}
			for c := range campaigns {
				if s%campaigns[c].step != campaigns[c].offset {
					continue
				}
				slots := intersect(available, dayparts[c][screens[s].zone])
				minutes := 0
				for _, v := range slots {
					minutes += v.to - v.from
				}
				hash.AddInt(len(slots))
				hash.AddInt(minutes)
				totals[c] += minutes
			}
		}
		for _, total := range totals {
			hash.AddInt(total)
		}
		return hash.Value()
	})
}
