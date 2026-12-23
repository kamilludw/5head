package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	screenCount  = 3000
	perIteration = 300
	week         = 168
	historyHours = 6 * week
	training     = 5 * week
)

type smoothing struct{ alpha, beta, gamma float64 }

type model struct {
	level, trend float64
	season       []float64
}

type forecast struct {
	chosen int
	error  float64
	hours  []float64
}

var candidates = makeCandidates()

func makeCandidates() []smoothing {
	var all []smoothing
	for _, alpha := range []float64{0.05, 0.2, 0.5} {
		for _, beta := range []float64{0, 0.01} {
			for _, gamma := range []float64{0.1, 0.4} {
				all = append(all, smoothing{alpha, beta, gamma})
			}
		}
	}
	return all
}

func mean(values []float64) float64 {
	sum := 0.0
	for _, value := range values {
		sum += value
	}
	return sum / float64(len(values))
}

func fit(history []float64, s smoothing) model {
	const middle = float64(week-1) / 2
	firstMean := mean(history[:week])
	trend := (mean(history[week:2*week]) - firstMean) / week
	level := firstMean + float64(trend*middle)
	season := make([]float64, week)
	for hour := range season {
		season[hour] = history[hour] - (firstMean + float64(trend*(float64(hour)-middle)))
	}

	for t := week; t < len(history); t++ {
		hour := t % week
		actual := history[t]
		previous := level
		level = float64(s.alpha*(actual-season[hour])) + float64((1-s.alpha)*(previous+trend))
		trend = float64(s.beta*(level-previous)) + float64((1-s.beta)*trend)
		season[hour] = float64(s.gamma*(actual-level)) + float64((1-s.gamma)*season[hour])
	}
	return model{level, trend, season}
}

func (m *model) nextWeek() []float64 {
	hours := make([]float64, week)
	for hour, seasonal := range m.season {
		hours[hour] = max(m.level+float64(float64(hour+1)*m.trend)+seasonal, 0)
	}
	return hours
}

func meanAbsoluteError(forecast, actual []float64) float64 {
	sum := 0.0
	for i := range forecast {
		sum += math.Abs(forecast[i] - actual[i])
	}
	return sum / float64(len(forecast))
}

func forecastNextWeek(history []float64) forecast {
	chosen := 0
	lowest := math.Inf(1)
	for i, candidate := range candidates {
		m := fit(history[:training], candidate)
		if err := meanAbsoluteError(m.nextWeek(), history[training:]); err < lowest {
			chosen = i
			lowest = err
		}
	}
	m := fit(history, candidates[chosen])
	return forecast{chosen, lowest, m.nextWeek()}
}

func drawNormal(rng *lib.Rng) float64 {
	radius := math.Sqrt(-2 * lib.Ln(1-rng.Float()))
	return float64(radius * lib.Cos(6.283185307179586*rng.Float()))
}

func drawHistory(s *lib.Screen) []float64 {
	rng := lib.NewRng(uint32(10_000 + s.ID))
	growth := float64((rng.Float() - 0.3) * 0.05)
	noise := 0.05 + float64(rng.Float()*0.25)
	hourly := lib.HourlyImpressions(s)
	history := make([]float64, historyHours)
	for t := range history {
		usual := hourly[t%week]
		if usual == 0 {
			continue
		}
		impressions := float64(float64(usual) * (1 + float64(growth*float64(t))/week) * (1 + float64(noise*drawNormal(rng))))
		history[t] = max(math.Floor(impressions+0.5), 0)
	}
	if rng.Below(4) == 0 {
		hours := 1 + rng.Below(24)
		start := rng.Below(historyHours)
		clear(history[start:min(start+hours, historyHours)])
	}
	return history
}

func main() {
	histories := make([]float64, 0, screenCount*historyHours)
	for _, s := range lib.MakePool(screenCount, 6) {
		histories = append(histories, drawHistory(&s)...)
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		first := lib.NewRng(uint32(i)).Below(screenCount)
		for n := range perIteration {
			screen := (first + n*7) % screenCount
			f := forecastNextWeek(histories[screen*historyHours : (screen+1)*historyHours])
			hash.AddInt(f.chosen)
			hash.AddFloat(f.error)
			for _, impressions := range f.hours {
				hash.AddFloat(impressions)
			}
		}
		return hash.Value()
	})
}
