package main

import (
	"cmp"
	"maps"
	"math"
	"slices"
)

// Pure rules of the market. No I/O; see spec/SPEC.md.

type maker struct {
	orderID, userID, price, remaining int
}

type fill struct {
	maker      maker
	qty        int
	takerPrice int
}

// matchOrder expects makers to be the crossing orders, best first.
func matchOrder(price, qty int, makers []maker) (fills []fill, remaining, spent int) {
	remaining = qty
	for _, m := range makers {
		if remaining == 0 {
			break
		}
		filled := min(remaining, m.remaining)
		takerPrice := 100 - m.price
		fills = append(fills, fill{m, filled, takerPrice})
		remaining -= filled
		spent += filled * takerPrice
	}
	return fills, remaining, spent + remaining*price
}

type trade struct {
	yesPrice, qty, makerID, takerID int
	takerOutcome                    string
	t                               int
}

type candle struct {
	T int `json:"t"`
	O int `json:"o"`
	H int `json:"h"`
	L int `json:"l"`
	C int `json:"c"`
	V int `json:"v"`
}

type trader struct {
	UserID int `json:"userId"`
	Volume int `json:"volume"`
	Pnl    int `json:"pnl"`
}

type analytics struct {
	Trades     int      `json:"trades"`
	LastPrice  *int     `json:"lastPrice"`
	VwapMilli  int      `json:"vwapMilli"`
	Candles    []candle `json:"candles"`
	TopTraders []trader `json:"topTraders"`
}

// analyse expects trades to be oldest first.
func analyse(trades []trade, bucket int) analytics {
	result := analytics{Trades: len(trades), Candles: []candle{}, TopTraders: []trader{}}
	if len(trades) == 0 {
		return result
	}
	last := trades[len(trades)-1].yesPrice
	result.LastPrice = &last

	traders := map[int]*trader{}
	addTrade := func(userID, qty, pnl int) {
		t, ok := traders[userID]
		if !ok {
			t = &trader{UserID: userID}
			traders[userID] = t
		}
		t.Volume += qty
		t.Pnl += pnl
	}

	notional, volume := 0, 0
	for _, tr := range trades {
		p, t := tr.yesPrice, tr.t-tr.t%bucket
		if n := len(result.Candles); n == 0 || result.Candles[n-1].T != t {
			result.Candles = append(result.Candles, candle{T: t, O: p, H: p, L: p, C: p})
		}
		c := &result.Candles[len(result.Candles)-1]
		c.H = max(c.H, p)
		c.L = min(c.L, p)
		c.C = p
		c.V += tr.qty
		notional += p * tr.qty
		volume += tr.qty

		takerPnl := (last - p) * tr.qty
		if tr.takerOutcome == "no" {
			takerPnl = -takerPnl
		}
		addTrade(tr.takerID, tr.qty, takerPnl)
		addTrade(tr.makerID, tr.qty, -takerPnl)
	}
	result.VwapMilli = 1000 * notional / volume

	for _, t := range traders {
		result.TopTraders = append(result.TopTraders, *t)
	}
	slices.SortFunc(result.TopTraders, func(a, b trader) int {
		return cmp.Or(cmp.Compare(b.Volume, a.Volume), cmp.Compare(a.UserID, b.UserID))
	})
	result.TopTraders = result.TopTraders[:min(10, len(result.TopTraders))]
	return result
}

type simulation struct {
	Paths       int    `json:"paths"`
	Steps       int    `json:"steps"`
	Yes         int    `json:"yes"`
	No          int    `json:"no"`
	Undecided   int    `json:"undecided"`
	MeanMilli   int    `json:"meanMilli"`
	Percentiles [5]int `json:"percentiles"`
}

func simulate(start, paths, steps int, seed uint32) simulation {
	var histogram [101]int
	s := seed ^ 0x9e3779b9
	if s == 0 {
		s = 1
	}
	yes, no := 0, 0

	for range paths {
		p := float64(start)
		bucket := -1
		for range steps {
			s ^= s << 13
			s ^= s >> 17
			s ^= s << 5
			// The conversion stops Go fusing the multiply and the add, which would round differently.
			p = p + float64((float64(s)/4294967296-0.5)*8)
			if p <= 0 {
				no++
				bucket = 0
				break
			}
			if p >= 100 {
				yes++
				bucket = 100
				break
			}
		}
		if bucket == -1 {
			bucket = int(math.Floor(p))
		}
		histogram[bucket]++
	}

	sum := 0
	for i, n := range histogram {
		sum += i * n
	}
	result := simulation{
		Paths: paths, Steps: steps, Yes: yes, No: no, Undecided: paths - yes - no, MeanMilli: 1000 * sum / paths,
	}
	for i, q := range []int{5, 25, 50, 75, 95} {
		result.Percentiles[i] = percentile(&histogram, (paths*q+99)/100)
	}
	return result
}

func percentile(histogram *[101]int, rank int) int {
	seen := 0
	for i, n := range histogram {
		seen += n
		if seen >= rank {
			return i
		}
	}
	return 100
}

type holding struct {
	userID, amount int
}

// payouts sums what each user is owed, by user id ascending, leaving out users owed nothing.
func payouts(holdings []holding) []holding {
	owed := map[int]int{}
	for _, h := range holdings {
		owed[h.userID] += h.amount
	}
	result := make([]holding, 0, len(owed))
	for _, userID := range slices.Sorted(maps.Keys(owed)) {
		if owed[userID] > 0 {
			result = append(result, holding{userID, owed[userID]})
		}
	}
	return result
}
