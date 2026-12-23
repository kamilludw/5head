package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	chainCount = 500
	prices     = 2000
)

// rule goes from a price to a price, in cents.
type rule func(price float64) float64

func scale(factor float64) rule {
	return func(price float64) float64 { return float64(price * factor) }
}

func add(amount float64) rule {
	return func(price float64) float64 { return price + amount }
}

func clamp(low, high float64) rule {
	return func(price float64) float64 { return min(max(price, low), high) }
}

func roundTo(step float64) rule {
	return func(price float64) float64 { return float64(math.Floor(price/step+0.5) * step) }
}

func when(threshold float64, above, below rule) rule {
	return func(price float64) float64 {
		if price >= threshold {
			return above(price)
		}
		return below(price)
	}
}

func everyNth(n int, r rule) rule {
	calls := 0
	return func(price float64) float64 {
		calls++
		if calls%n == 0 {
			return r(price)
		}
		return price
	}
}

// towardsMean pulls each price towards the mean of all it has seen.
func towardsMean(weight float64) rule {
	count, mean := 0.0, 0.0
	return func(price float64) float64 {
		count++
		mean += (price - mean) / count
		return price + float64((mean-price)*weight)
	}
}

func compose(first, second rule) rule {
	return func(price float64) float64 { return second(first(price)) }
}

func drawSimpleRule(rng *lib.Rng) rule {
	switch rng.Below(4) {
	case 0:
		return scale(0.8 + float64(rng.Float()*0.4))
	case 1:
		return add(float64((rng.Float() - 0.4) * 200))
	case 2:
		low := 50 + float64(rng.Float()*400)
		return clamp(low, low+200+float64(rng.Float()*1500))
	default:
		return roundTo(float64(5 * (1 + rng.Below(10))))
	}
}

func drawRule(rng *lib.Rng) rule {
	switch rng.Below(8) {
	case 4, 5:
		threshold := 200 + float64(rng.Float()*1200)
		above := drawSimpleRule(rng)
		below := drawSimpleRule(rng)
		return when(threshold, above, below)
	case 6:
		n := 2 + rng.Below(9)
		return everyNth(n, drawSimpleRule(rng))
	case 7:
		return towardsMean(float64(rng.Float() * 0.5))
	default:
		return drawSimpleRule(rng)
	}
}

func drawChain(rng *lib.Rng) rule {
	length := 3 + rng.Below(6)
	chain := drawRule(rng)
	for range length - 1 {
		chain = compose(chain, drawRule(rng))
	}
	return chain
}

func main() {
	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		chains := make([]struct {
			rule  rule
			total float64
		}, chainCount)
		for c := range chains {
			chains[c].rule = drawChain(rng)
		}
		for range prices {
			price := 50 + float64(rng.Float()*1950)
			for c := range chains {
				chains[c].total += chains[c].rule(price)
			}
		}
		hash := lib.NewHash()
		for _, chain := range chains {
			hash.AddFloat(chain.total)
		}
		return hash.Value()
	})
}
