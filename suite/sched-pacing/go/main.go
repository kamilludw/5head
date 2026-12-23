package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	flightDays    = 28
	campaignCount = 120
	gain          = 2.0
	maxCorrection = 0.2
	minRate       = 0.25
	maxRate       = 4.0
)

// forecast is what a screen is expected to deliver, by hour of the week and by day of the week.
type forecast struct {
	hours []int32
	days  [7]int
}

type campaign struct {
	countries         []string
	category          int
	firstDay, lastDay int
	goal              int
	served            int

	// The fields below are set by the daily replan.
	aim         float64
	servedToday int
	reachable   int // forecast for today of the screens it can use
	rate        float64
}

// line is what a campaign wants from one screen today.
type line struct {
	campaign     *campaign
	quota, asked float64
}

// spike says that other buyers take taken of a country's impressions before hour until.
type spike struct {
	until int
	taken float64
}

func forecastOf(screen *lib.Screen) forecast {
	f := forecast{hours: lib.HourlyImpressions(screen)}
	for hour, impressions := range f.hours {
		f.days[hour/24] += int(impressions)
	}
	return f
}

func (c *campaign) mayRun(screen *lib.Screen) bool {
	return slices.Contains(c.countries, screen.Country) && screen.BlockedCategories>>c.category&1 == 0
}

func (c *campaign) isInFlight(day int) bool {
	return c.firstDay <= day && day <= c.lastDay
}

func clamp(x, low, high float64) float64 {
	return min(max(x, low), high)
}

func drawCampaign(rng *lib.Rng, pool []lib.Screen, forecasts []forecast) *campaign {
	countries := make([]string, 3)
	for k := range countries {
		countries[k] = lib.Countries[rng.Below(12)]
	}
	category := rng.Below(lib.CategoryCount)
	firstDay := rng.Below(flightDays - 6)
	lastDay := firstDay + 6 + rng.Below(flightDays-6-firstDay)
	percent := 1 + rng.Below(8)
	c := &campaign{countries: countries, category: category, firstDay: firstDay, lastDay: lastDay, rate: 1}
	supply := 0
	for s := range pool {
		if !c.mayRun(&pool[s]) {
			continue
		}
		for day := firstDay; day <= lastDay; day++ {
			supply += forecasts[s].days[day%7]
		}
	}
	c.goal = supply * percent / 100
	return c
}

type network struct {
	pool      []lib.Screen
	forecasts []forecast
	campaigns []*campaign
	eligible  [][]*campaign // campaigns that may run on each screen
	lines     [][]line
	downUntil []int // first hour at which each screen is up again
	spikes    map[string]spike
}

func newNetwork(pool []lib.Screen, forecasts []forecast, campaigns []*campaign) *network {
	n := &network{
		pool:      pool,
		forecasts: forecasts,
		campaigns: campaigns,
		eligible:  make([][]*campaign, len(pool)),
		lines:     make([][]line, len(pool)),
		downUntil: make([]int, len(pool)),
		spikes:    map[string]spike{},
	}
	for s := range pool {
		for _, c := range campaigns {
			if c.mayRun(&pool[s]) {
				n.eligible[s] = append(n.eligible[s], c)
			}
		}
	}
	return n
}

func (n *network) disturb(rng *lib.Rng, hour int) {
	if rng.Below(2) == 0 {
		screen := rng.Below(len(n.pool))
		n.downUntil[screen] = hour + 4 + rng.Below(60)
	}
	if rng.Below(24) == 0 {
		country := lib.Countries[rng.Below(12)]
		until := hour + 3 + rng.Below(10)
		n.spikes[country] = spike{until: until, taken: 0.4 + float64(rng.Float()*0.5)}
	}
}

func (n *network) replan(day int) {
	weekday := day % 7
	for _, c := range n.campaigns {
		if !c.isInFlight(day) {
			continue
		}
		c.aim = float64(max(c.goal-c.served, 0)) / float64(c.lastDay-day+1)
		c.servedToday = 0
		c.reachable = 0
		c.rate = 1
	}
	for s, eligible := range n.eligible {
		n.lines[s] = nil
		if n.downUntil[s] > day*24 {
			continue
		}
		for _, c := range eligible {
			if c.aim > 0 && c.isInFlight(day) {
				n.lines[s] = append(n.lines[s], line{campaign: c})
				c.reachable += n.forecasts[s].days[weekday]
			}
		}
	}
	for s, lines := range n.lines {
		for k := range lines {
			c := lines[k].campaign
			lines[k].quota = c.aim * float64(n.forecasts[s].days[weekday]) / float64(c.reachable)
		}
	}
}

func (n *network) serve(hour int) {
	for s, lines := range n.lines {
		expected := float64(n.forecasts[s].hours[hour%168])
		if expected == 0 || len(lines) == 0 || n.downUntil[s] > hour {
			continue
		}
		supply := expected
		if spike, ok := n.spikes[n.pool[s].Country]; ok && spike.until > hour {
			supply = math.Floor(expected * (1 - spike.taken))
		}
		shareOfDay := expected / float64(n.forecasts[s].days[hour/24%7])
		asked := 0.0
		for k := range lines {
			l := &lines[k]
			l.asked = float64(l.quota * shareOfDay * l.campaign.rate)
			asked += l.asked
		}
		scale := 1.0
		if asked > supply {
			scale = supply / asked
		}
		for _, l := range lines {
			l.campaign.servedToday += int(l.asked * scale)
		}
	}
}

func (n *network) steer(day int, shareOfDay float64) {
	for _, c := range n.campaigns {
		if c.aim == 0 || !c.isInFlight(day) {
			continue
		}
		behind := (float64(c.aim*shareOfDay) - float64(c.servedToday)) / c.aim
		correction := clamp(float64(gain*behind), -maxCorrection, maxCorrection)
		c.rate = clamp(c.rate*(1+correction), minRate, maxRate)
	}
}

func main() {
	pool := lib.MakePool(650, 4)
	forecasts := make([]forecast, len(pool))
	var networkForecast [168]int
	for s := range pool {
		forecasts[s] = forecastOf(&pool[s])
		for hour, impressions := range forecasts[s].hours {
			networkForecast[hour] += int(impressions)
		}
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		campaigns := make([]*campaign, campaignCount)
		for k := range campaigns {
			campaigns[k] = drawCampaign(rng, pool, forecasts)
		}
		n := newNetwork(pool, forecasts, campaigns)
		for day := range flightDays {
			n.replan(day)
			today := networkForecast[day%7*24:][:24]
			wholeDay := 0
			for _, expected := range today {
				wholeDay += expected
			}
			soFar := 0
			for hourOfDay, expected := range today {
				hour := day*24 + hourOfDay
				n.disturb(rng, hour)
				n.serve(hour)
				soFar += expected
				n.steer(day, float64(soFar)/float64(wholeDay))
			}
			for _, c := range campaigns {
				if !c.isInFlight(day) {
					continue
				}
				c.served += c.servedToday
				hash.AddInt(c.served)
				hash.AddFloat(c.rate)
			}
		}
		for _, c := range campaigns {
			hash.AddInt(c.goal)
			hash.AddInt(max(c.goal-c.served, 0))
		}
		return hash.Value()
	})
}
