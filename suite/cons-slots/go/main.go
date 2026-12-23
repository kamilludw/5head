package main

import (
	"math/bits"
	"slices"

	lib "fivehead/lib/go"
)

const (
	instances   = 250
	nodeLimit   = 2_000
	advertisers = 16
	// categories is the number used here; few, so that they get in each other's way.
	categories = 12
	// slackSeconds is how much of its slot a creative may leave unused.
	slackSeconds = 5
	none         = -1
)

var seconds = []int{10, 10, 10, 15, 15, 20}

type creative struct {
	advertiser, category, seconds int
	most, least                   int // plays in one pass of the loop
}

type pin struct{ slot, creative int }

// loop is what to fill: the last slot is followed by the first.
// It has at most 32 creatives, so that a set of them fits an integer.
type loop struct {
	slotSeconds       []int
	creatives         []creative
	blockedCategories uint32   // bit c is set if category c may not run on this screen
	exclusions        [][2]int // pairs of categories that may not share a loop
	pins              []pin
}

type outcome uint32

const (
	solved outcome = iota
	infeasible
	gaveUp
)

func (c *creative) fits(slotSeconds int) bool {
	return c.seconds <= slotSeconds && slotSeconds <= c.seconds+slackSeconds
}

func drawLoop(rng *lib.Rng, blockedCategories uint32) *loop {
	l := &loop{slotSeconds: make([]int, 20+rng.Below(9)), blockedCategories: blockedCategories}
	total := 0
	for slot := range l.slotSeconds {
		l.slotSeconds[slot] = seconds[rng.Below(len(seconds))]
		total += l.slotSeconds[slot]
	}
	loopsPerHour := 3600 / total
	var categoryOf [advertisers]int
	for a := range categoryOf {
		categoryOf[a] = rng.Below(categories)
	}
	l.creatives = make([]creative, 24+rng.Below(9))
	for k := range l.creatives {
		advertiser := rng.Below(advertisers)
		c := creative{advertiser: advertiser, category: categoryOf[advertiser], seconds: seconds[rng.Below(len(seconds))]}
		c.most = (10 + rng.Below(30)) / loopsPerHour
		guaranteed := max(rng.Below(8)-5, 0)
		// Nobody guarantees plays that a cap or the screen forbids.
		if blockedCategories>>c.category&1 == 0 {
			c.least = min(guaranteed, c.most)
		}
		l.creatives[k] = c
	}
	for range 2 {
		category := rng.Below(categories)
		l.exclusions = append(l.exclusions, [2]int{category, (category + 1 + rng.Below(categories-1)) % categories})
	}
	for range rng.Below(4) {
		c := rng.Below(len(l.creatives))
		slot := rng.Below(len(l.slotSeconds))
		taken := slices.ContainsFunc(l.pins, func(p pin) bool { return p.slot == slot })
		if l.creatives[c].fits(l.slotSeconds[slot]) && !taken {
			l.pins = append(l.pins, pin{slot, c})
		}
	}
	return l
}

// setOf returns the set of creatives that test accepts, as bits.
func setOf(creatives []creative, test func(c *creative) bool) uint32 {
	set := uint32(0)
	for k := range creatives {
		if test(&creatives[k]) {
			set |= 1 << k
		}
	}
	return set
}

type change struct {
	slot   int
	domain uint32
}

// solver backtracks with forward checking: every open slot keeps the set of creatives that may still go there.
type solver struct {
	nodes     int
	placed    []int // creative in each slot, or none
	creatives []creative
	pins      []pin
	domains   []uint32
	plays     []int
	trail     []change // domains as they were before each change, to undo it

	// For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop.
	sameCategory, sameAdvertiser, excluded []uint32
}

func newSolver(l *loop) *solver {
	s := &solver{
		placed:         make([]int, len(l.slotSeconds)),
		creatives:      l.creatives,
		pins:           l.pins,
		domains:        make([]uint32, len(l.slotSeconds)),
		plays:          make([]int, len(l.creatives)),
		sameCategory:   make([]uint32, len(l.creatives)),
		sameAdvertiser: make([]uint32, len(l.creatives)),
		excluded:       make([]uint32, len(l.creatives)),
	}
	for slot, slotSeconds := range l.slotSeconds {
		s.placed[slot] = none
		s.domains[slot] = setOf(l.creatives, func(c *creative) bool {
			return c.most > 0 && c.fits(slotSeconds) && l.blockedCategories>>c.category&1 == 0
		})
	}
	for k, a := range l.creatives {
		s.sameCategory[k] = setOf(l.creatives, func(b *creative) bool { return a.category == b.category })
		s.sameAdvertiser[k] = setOf(l.creatives, func(b *creative) bool { return a.advertiser == b.advertiser })
		s.excluded[k] = setOf(l.creatives, func(b *creative) bool {
			return slices.Contains(l.exclusions, [2]int{a.category, b.category}) ||
				slices.Contains(l.exclusions, [2]int{b.category, a.category})
		})
	}
	return s
}

func (s *solver) solve() outcome {
	for _, p := range s.pins {
		if s.domains[p.slot]>>p.creative&1 == 0 || !s.place(p.slot, p.creative) {
			return infeasible
		}
	}
	if !s.meetsMinimums() {
		return infeasible
	}
	return s.search()
}

func (s *solver) search() outcome {
	slot := s.tightestSlot()
	if slot == none {
		return solved
	}
	domain := s.domains[slot]
	owed := s.owedCreatives()
	for _, choices := range [2]uint32{domain & owed, domain &^ owed} {
		for rest := choices; rest != 0; rest &= rest - 1 {
			if s.nodes == nodeLimit {
				return gaveUp
			}
			s.nodes++
			mark := len(s.trail)
			creative := bits.TrailingZeros32(rest)
			if s.place(slot, creative) && s.meetsMinimums() {
				if result := s.search(); result != infeasible {
					return result
				}
			}
			s.undo(slot, creative, mark)
		}
	}
	return infeasible
}

// tightestSlot returns the open slot with the fewest candidates, the first of equals.
func (s *solver) tightestSlot() int {
	best, fewest := none, 33
	for slot, domain := range s.domains {
		if s.placed[slot] != none {
			continue
		}
		if count := bits.OnesCount32(domain); count < fewest {
			best, fewest = slot, count
		}
	}
	return best
}

func (s *solver) owedCreatives() uint32 {
	owed := uint32(0)
	for c := range s.creatives {
		if s.plays[c] < s.creatives[c].least {
			owed |= 1 << c
		}
	}
	return owed
}

// place fills a slot and narrows the open ones; false if one of them has no candidate left.
func (s *solver) place(slot, c int) bool {
	size := len(s.placed)
	s.placed[slot] = c
	s.plays[c]++
	usedUp := uint32(0)
	if s.plays[c] == s.creatives[c].most {
		usedUp = 1 << c
	}
	for other, domain := range s.domains {
		if s.placed[other] != none {
			continue
		}
		apart := max(slot-other, other-slot)
		distance := min(apart, size-apart)
		barred := usedUp | s.excluded[c]
		if distance == 1 {
			barred |= s.sameCategory[c]
		}
		if distance <= 2 {
			barred |= s.sameAdvertiser[c]
		}
		if domain&barred == 0 {
			continue
		}
		s.trail = append(s.trail, change{other, domain})
		s.domains[other] = domain &^ barred
		if s.domains[other] == 0 {
			return false
		}
	}
	return true
}

func (s *solver) undo(slot, creative, mark int) {
	for _, c := range slices.Backward(s.trail[mark:]) {
		s.domains[c.slot] = c.domain
	}
	s.trail = s.trail[:mark]
	s.plays[creative]--
	s.placed[slot] = none
}

// meetsMinimums tells whether the open slots still have room for every play that is owed.
func (s *solver) meetsMinimums() bool {
	open := 0
	for _, c := range s.placed {
		if c == none {
			open++
		}
	}
	totalOwed := 0
	for c := range s.creatives {
		owed := s.creatives[c].least - s.plays[c]
		if owed <= 0 {
			continue
		}
		totalOwed += owed
		candidates := 0
		for slot, domain := range s.domains {
			if s.placed[slot] == none {
				candidates += int(domain >> c & 1)
			}
		}
		if candidates < owed {
			return false
		}
	}
	return totalOwed <= open
}

func main() {
	pool := lib.MakePool(2_000, 5)

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range instances {
			s := newSolver(drawLoop(rng, pool[rng.Below(len(pool))].BlockedCategories))
			result := s.solve()
			hash.Add(uint32(result))
			hash.AddInt(s.nodes)
			if result == solved {
				for _, creative := range s.placed {
					hash.AddInt(creative)
				}
			}
		}
		return hash.Value()
	})
}
