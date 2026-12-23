package main

import (
	"fmt"

	lib "fivehead/lib/go"
)

const (
	deviceCount   = 2000
	campaignCount = 60
	requests      = 100_000

	hour         = 3600
	day          = 86_400
	sweepSeconds = 7200
	none         = 0xffffffff
)

type campaign struct {
	perHour, perDay                     int
	served, refusedByHour, refusedByDay int
}

type verdict int

const (
	free verdict = iota
	refusedByHour
	refusedByDay
)

// servings holds when one campaign was shown to one device within the last day, oldest first.
type servings struct{ times []int }

// expire forgets what is older than a day and returns how many that were.
func (s *servings) expire(now int) int {
	first := 0
	for first < len(s.times) && s.times[first] <= now-day {
		first++
	}
	s.times = s.times[first:]
	return first
}

func (s *servings) countLastHour(now int) int {
	first := len(s.times)
	for first > 0 && s.times[first-1] > now-hour {
		first--
	}
	return len(s.times) - first
}

// caps maps a device to its campaigns.
type caps map[string]map[int]*servings

func (c caps) check(device string, id int, limits *campaign, now int) verdict {
	s := c[device][id]
	if s == nil {
		return free
	}
	s.expire(now)
	if len(s.times) >= limits.perDay {
		return refusedByDay
	}
	if s.countLastHour(now) >= limits.perHour {
		return refusedByHour
	}
	return free
}

func (c caps) add(device string, id, now int) {
	campaigns := c[device]
	if campaigns == nil {
		campaigns = map[int]*servings{}
		c[device] = campaigns
	}
	s := campaigns[id]
	if s == nil {
		s = &servings{}
		campaigns[id] = s
	}
	s.times = append(s.times, now)
}

func (c caps) sweep(now int) (dropped, entries int) {
	for device, campaigns := range c {
		for id, s := range campaigns {
			dropped += s.expire(now)
			if len(s.times) == 0 {
				delete(campaigns, id)
			}
		}
		entries += len(campaigns)
		if len(campaigns) == 0 {
			delete(c, device)
		}
	}
	return dropped, entries
}

// drawSkewed returns an index below n; low ones are more likely.
func drawSkewed(rng *lib.Rng, n int) int {
	u := rng.Float()
	return int(u * u * float64(n))
}

// serve serves the first candidate that is under its caps.
func serve(c caps, campaigns []campaign, device string, candidates []int, now int) (int, bool) {
	for _, id := range candidates {
		campaign := &campaigns[id]
		switch c.check(device, id, campaign, now) {
		case free:
			c.add(device, id, now)
			campaign.served++
			return id, true
		case refusedByHour:
			campaign.refusedByHour++
		case refusedByDay:
			campaign.refusedByDay++
		}
	}
	return 0, false
}

func main() {
	deviceRng := lib.NewRng(31)
	devices := make([]string, deviceCount)
	for d := range devices {
		devices[d] = fmt.Sprintf("%08x%08x", deviceRng.Next(), deviceRng.Next())
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		campaigns := make([]campaign, campaignCount)
		for id := range campaigns {
			perHour := 1 + rng.Below(3)
			campaigns[id] = campaign{perHour: perHour, perDay: perHour + rng.Below(6)}
		}
		c := caps{}
		hash := lib.NewHash()
		now := 0
		nextSweep := sweepSeconds
		for range requests {
			now += rng.Below(5)
			device := devices[drawSkewed(rng, deviceCount)]
			candidates := make([]int, 2+rng.Below(5))
			for n := range candidates {
				candidates[n] = drawSkewed(rng, campaignCount)
			}
			if now >= nextSweep {
				dropped, entries := c.sweep(now)
				hash.AddInt(dropped)
				hash.AddInt(len(c))
				hash.AddInt(entries)
				nextSweep += sweepSeconds
			}
			if id, served := serve(c, campaigns, device, candidates, now); served {
				hash.AddInt(id)
			} else {
				hash.Add(none)
			}
		}
		for _, campaign := range campaigns {
			hash.AddInt(campaign.served)
			hash.AddInt(campaign.refusedByHour)
			hash.AddInt(campaign.refusedByDay)
		}
		return hash.Value()
	})
}
