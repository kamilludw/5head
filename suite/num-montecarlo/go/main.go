package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	campaignCount = 16
	pathCount     = 1000
)

var (
	weekdays    = []float64{0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8}
	percentiles = []int{10, 50, 90}
)

type campaign struct {
	days       int
	breaks     float64 // ad breaks on offer on an average day
	winRate    float64
	outageRate float64
	goal       int
	dailyCap   int
}

type path struct {
	weekly     []int // plays delivered by the end of each week
	finishedOn int   // the day on which the goal was reached, from 1; 0 if it was not
}

type forecast struct {
	weeklyPercentiles [][]int
	onGoal            int
	finishingDays     int
	mean, deviation   float64
}

func drawCampaign(rng *lib.Rng) campaign {
	days := 7 * (1 + rng.Below(4))
	breaks := 6 + float64(rng.Float()*20)
	winRate := 0.2 + float64(rng.Float()*0.4)
	outageRate := rng.Float() * 0.05
	ambition := 0.8 + float64(rng.Float()*0.3)
	goal := int(float64(days) * breaks * winRate * ambition)
	dailyCap := int(math.Ceil(float64(goal) * 1.5 / float64(days)))
	return campaign{days, breaks, winRate, outageRate, goal, dailyCap}
}

func poisson(rng *lib.Rng, mean float64) int {
	limit := lib.Exp(-mean)
	product := rng.Float()
	count := 0
	for product > limit {
		product *= rng.Float()
		count++
	}
	return count
}

func power(base float64, exponent int) float64 {
	result := 1.0
	for n := exponent; n > 0; n /= 2 {
		if n%2 == 1 {
			result *= base
		}
		base *= base
	}
	return result
}

// binomial returns the number of successes in n trials, by inversion.
func binomial(rng *lib.Rng, n int, p float64) int {
	odds := p / (1 - p)
	chance := float64(power(1-p, n))
	u := rng.Float()
	successes := 0
	for u > chance && successes < n {
		u -= chance
		successes++
		chance = float64(chance * (float64(n+1)*odds/float64(successes) - odds))
	}
	return successes
}

func simulate(rng *lib.Rng, c *campaign) path {
	demand := 0.75 + float64(rng.Float()*0.5)
	var p path
	delivered := 0
	for day := range c.days {
		if delivered < c.goal {
			outage := rng.Float() < c.outageRate
			mean := c.breaks * weekdays[day%7] * demand
			if outage {
				mean *= 0.25
			}
			offered := poisson(rng, mean)
			rate := c.winRate
			if delivered*c.days < c.goal*day {
				rate = min(0.95, c.winRate*1.3)
			}
			delivered += min(binomial(rng, offered, rate), c.dailyCap, c.goal-delivered)
			if delivered == c.goal {
				p.finishedOn = day + 1
			}
		}
		if day%7 == 6 {
			p.weekly = append(p.weekly, delivered)
		}
	}
	return p
}

func makeForecast(rng *lib.Rng, c *campaign) forecast {
	paths := make([]path, pathCount)
	for i := range paths {
		paths[i] = simulate(rng, c)
	}
	var f forecast
	weeks := c.days / 7
	for week := range weeks {
		sorted := make([]int, pathCount)
		for i, p := range paths {
			sorted[i] = p.weekly[week]
		}
		slices.Sort(sorted)
		values := make([]int, len(percentiles))
		for i, percentile := range percentiles {
			values[i] = sorted[pathCount*percentile/100-1]
		}
		f.weeklyPercentiles = append(f.weeklyPercentiles, values)
	}
	plays := 0
	for _, p := range paths {
		plays += p.weekly[weeks-1]
		if p.finishedOn == 0 {
			continue
		}
		f.onGoal++
		f.finishingDays += p.finishedOn
	}
	f.mean = float64(plays) / pathCount
	squares := 0.0
	for _, p := range paths {
		deviation := float64(p.weekly[weeks-1]) - f.mean
		squares += float64(deviation * deviation)
	}
	f.deviation = math.Sqrt(squares / pathCount)
	return f
}

func main() {
	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range campaignCount {
			c := drawCampaign(rng)
			f := makeForecast(rng, &c)
			hash.AddInt(c.goal)
			for _, week := range f.weeklyPercentiles {
				for _, plays := range week {
					hash.AddInt(plays)
				}
			}
			hash.AddInt(f.onGoal)
			hash.AddInt(f.finishingDays)
			hash.AddFloat(f.mean)
			hash.AddFloat(f.deviation)
		}
		return hash.Value()
	})
}
