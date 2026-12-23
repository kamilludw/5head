package main

import (
	"math"
	"sync"

	lib "fivehead/lib/go"
)

const (
	screenCount    = 20_000
	historyDays    = 168
	windowDays     = 112
	forecastDays   = 14
	threads        = 4
	trendSmoothing = 0.02
)

var (
	weekdays       = [7]int{95, 100, 100, 105, 120, 110, 70}
	smoothingPairs = []smoothing{{0.1, 0.1}, {0.1, 0.3}, {0.3, 0.1}, {0.3, 0.3}, {0.5, 0.1}, {0.5, 0.3}}
)

type smoothing struct{ alpha, gamma float64 }

type model struct {
	level, trend float64
	season       [7]float64
	days         int
}

func mean(values []int32) float64 {
	sum := 0.0
	for _, value := range values {
		sum += float64(value)
	}
	return sum / float64(len(values))
}

func fit(values []int32, s smoothing) model {
	level := mean(values[:7])
	trend := (mean(values[7:14]) - level) / 7
	m := model{days: len(values)}
	for day := range m.season {
		m.season[day] = float64(values[day]) - level
	}
	for day := 7; day < len(values); day++ {
		value := float64(values[day])
		seasonal := m.season[day%7]
		before := level
		level = float64(s.alpha*(value-seasonal)) + float64((1-s.alpha)*(before+trend))
		trend = float64(trendSmoothing*(level-before)) + float64((1-trendSmoothing)*trend)
		m.season[day%7] = float64(s.gamma*(value-level)) + float64((1-s.gamma)*seasonal)
	}
	m.level, m.trend = level, trend
	return m
}

// predict takes 0 for the first day after the ones the model was fitted to.
func (m *model) predict(ahead int) float64 {
	return m.level + float64(float64(ahead+1)*m.trend) + m.season[(m.days+ahead)%7]
}

func testError(window []int32, s smoothing) float64 {
	m := fit(window[:windowDays-forecastDays], s)
	sum := 0.0
	for ahead := range forecastDays {
		sum += math.Abs(float64(window[m.days+ahead]) - m.predict(ahead))
	}
	return sum
}

// forecastScreen fills forecast and returns the index of the smoothing pair it used.
func forecastScreen(window, forecast []int32) int {
	winner, lowest := 0, math.Inf(1)
	for i, s := range smoothingPairs {
		if e := testError(window, s); e < lowest {
			winner, lowest = i, e
		}
	}
	m := fit(window, smoothingPairs[winner])
	for ahead := range forecast {
		forecast[ahead] = int32(max(0, math.Floor(m.predict(ahead)+0.5)))
	}
	return winner
}

// makeHistory returns historyDays values per screen.
func makeHistory(pool []lib.Screen) []int32 {
	history := make([]int32, 0, len(pool)*historyDays)
	for i := range pool {
		rng := lib.NewRng(uint32(pool[i].ID))
		growth := rng.Below(5) - 2
		for day := range historyDays {
			noise := 80 + rng.Below(41)
			scaled := pool[i].WeeklyImpressions * weekdays[day%7] * (1000 + growth*day) * noise
			history = append(history, int32(scaled/70_000_000))
		}
	}
	return history
}

func main() {
	history := makeHistory(lib.MakePool(screenCount, 1))
	forecasts := make([]int32, screenCount*forecastDays)
	winners := make([]int, screenCount)

	lib.Run(func(i int) uint32 {
		startDay := i % (historyDays - windowDays)
		var wg sync.WaitGroup
		for t := range threads {
			wg.Go(func() {
				for s := t * screenCount / threads; s < (t+1)*screenCount/threads; s++ {
					start := s*historyDays + startDay
					forecast := forecasts[s*forecastDays : (s+1)*forecastDays]
					winners[s] = forecastScreen(history[start:start+windowDays], forecast)
				}
			})
		}
		wg.Wait()

		hash := lib.NewHash()
		for _, forecast := range forecasts {
			hash.AddInt(int(forecast))
		}
		for _, winner := range winners {
			hash.AddInt(winner)
		}
		return hash.Value()
	})
}
