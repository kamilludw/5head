package main

import (
	"math"

	lib "fivehead/lib/go"
)

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range 20_000 {
			x := (rng.Float() - 0.5) * 40
			for _, y := range []float64{lib.Sin(x), lib.Cos(x), lib.Exp(x), lib.Ln(math.Abs(x) + 1e-9)} {
				hash.AddFloat(y)
			}
		}
		bytes := make([]byte, rng.Below(1000))
		for j := range bytes {
			bytes[j] = byte(rng.Below(256))
		}
		hash.AddBytes(bytes)
		pool := lib.MakePool(2000, uint32(i))
		for j := range pool {
			lib.HashScreen(hash, &pool[j])
			for _, n := range lib.HourlyImpressions(&pool[j]) {
				hash.AddInt(int(n))
			}
		}
		return hash.Value()
	})
}
