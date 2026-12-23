package main

import (
	"math/bits"
	"slices"

	lib "fivehead/lib/go"
)

const (
	audience     = 200_000
	words        = audience / 32
	registerBits = 12
	registers    = 1 << registerBits
	maxRank      = 32 - registerBits + 1
	topFrequency = 10
	// HyperLogLog's bias correction, 0.7213 / (1 + 1.079 / registers).
	alpha = 0.7211100396160289
)

var inversePowers = func() (powers [maxRank + 1]float64) {
	for rank := range powers {
		powers[rank] = 1 / float64(int(1)<<rank)
	}
	return powers
}()

// panel is who saw one screen: exactly, and as a sketch.
type panel struct {
	viewers []uint32
	sketch  []uint8
}

// mix is the murmur3 finaliser.
func mix(h uint32) uint32 {
	h = (h ^ h>>16) * 0x85ebca6b
	h = (h ^ h>>13) * 0xc2b2ae35
	return h ^ h>>16
}

func makePanel(s *lib.Screen) panel {
	rng := lib.NewRng(uint32(s.ID))
	p := panel{viewers: make([]uint32, words), sketch: make([]uint8, registers)}
	for range s.WeeklyImpressions / 4 {
		u := rng.Float()
		person := uint32(u * u * audience)
		p.viewers[person/32] |= 1 << (person % 32)
		hash := mix(person + 1)
		register := hash >> (32 - registerBits)
		// The guard bit ends the run of zeros where the hash does.
		rank := uint8(bits.LeadingZeros32(hash<<registerBits|1<<(registerBits-1)) + 1)
		p.sketch[register] = max(p.sketch[register], rank)
	}
	return p
}

// reachCurve returns the exact reach after each screen of the plan.
func reachCurve(plan []panel) []int {
	union := make([]uint32, words)
	curve := make([]int, len(plan))
	for i, p := range plan {
		reach := 0
		for w, viewers := range p.viewers {
			union[w] |= viewers
			reach += bits.OnesCount32(union[w])
		}
		curve[i] = reach
	}
	return curve
}

// frequencies returns how many people saw the plan once, twice, and so on; the last entry is topFrequency or more.
func frequencies(plan []panel) []int {
	contacts := make([]uint8, audience)
	for _, p := range plan {
		for w, word := range p.viewers {
			for ; word != 0; word &= word - 1 {
				contacts[w*32+bits.TrailingZeros32(word)]++
			}
		}
	}
	people := make([]int, topFrequency+1)
	for _, n := range contacts {
		people[min(n, topFrequency)]++
	}
	return people[1:]
}

func estimateReach(plan []panel) float64 {
	union := make([]uint8, registers)
	for _, p := range plan {
		for r, rank := range p.sketch {
			union[r] = max(union[r], rank)
		}
	}
	sum := 0.0
	zeros := 0
	for _, rank := range union {
		sum += inversePowers[rank]
		if rank == 0 {
			zeros++
		}
	}
	estimate := alpha * registers * registers / sum
	if estimate <= 2.5*registers && zeros > 0 {
		return registers * lib.Ln(registers/float64(zeros))
	}
	return estimate
}

func drawPlan(rng *lib.Rng, panels []panel) []panel {
	size := 6 + rng.Below(15)
	chosen := make([]int, 0, size)
	for len(chosen) < size {
		if screen := rng.Below(len(panels)); !slices.Contains(chosen, screen) {
			chosen = append(chosen, screen)
		}
	}
	plan := make([]panel, size)
	for i, screen := range chosen {
		plan[i] = panels[screen]
	}
	return plan
}

func main() {
	pool := lib.MakePool(400, 2)
	panels := make([]panel, len(pool))
	for i := range pool {
		panels[i] = makePanel(&pool[i])
	}

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range 24 {
			plan := drawPlan(rng, panels)
			for _, reach := range reachCurve(plan) {
				hash.AddInt(reach)
			}
			for _, people := range frequencies(plan) {
				hash.AddInt(people)
			}
			hash.AddFloat(estimateReach(plan))
		}
		return hash.Value()
	})
}
