package main

import (
	"cmp"
	"fmt"
	"maps"
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	bidCount            = 240_000
	noticesPerIteration = 200_000
	campaignCount       = 40
	reasonCount         = 4

	minuteMs = 60_000
	dedupeMs = 10 * minuteMs
	joinMs   = 15 * minuteMs
)

var slotSeconds = []int{10, 15, 20, 30}

type notice struct {
	id, bid       string
	campaign      int
	at, arrivedAt int
	detail        detail
}

// detail is a win, a loss or a play.
type detail interface{ isDetail() }

type win struct{ priceCents int }
type loss struct{ reason int }
type play struct{ seconds int }

func (win) isDetail()  {}
func (loss) isDetail() {}
func (play) isDetail() {}

type sums struct {
	wins, spendCents   int
	losses             [reasonCount]int // by reason
	plays, seconds     int
	pairs, pairedCents int
	delayMs            int // from win to play, summed over the pairs
}

// --- The pipeline

type pipeline struct {
	hash     *lib.Hash
	lateness int

	known            map[string]struct{}
	knownByArrival   []*notice
	waiting          map[string]*notice // by bid: the half of a pair that came first
	waitingByArrival []*notice

	windows   map[int]map[int]*sums
	firstOpen int // the minutes before this one are closed

	duplicates, late   int
	unplayed, orphaned [campaignCount]int
}

func newPipeline(hash *lib.Hash, lateness int) *pipeline {
	return &pipeline{
		hash:     hash,
		lateness: lateness,
		known:    map[string]struct{}{},
		waiting:  map[string]*notice{},
		windows:  map[int]map[int]*sums{},
	}
}

func (p *pipeline) process(n *notice) {
	p.forgetIDs(n.arrivedAt - dedupeMs)
	p.giveUp(n.arrivedAt - joinMs)
	if _, ok := p.known[n.id]; ok {
		p.duplicates++
		return
	}
	p.known[n.id] = struct{}{}
	p.knownByArrival = append(p.knownByArrival, n)

	minute := n.at / minuteMs
	if minute < p.firstOpen {
		p.late++
		return
	}
	p.count(n, p.sumsOf(minute, n.campaign))
	p.closeBefore((n.at - p.lateness) / minuteMs)
}

func (p *pipeline) finish() {
	p.closeBefore(math.MaxInt)
	for _, n := range []int{p.duplicates, p.late, len(p.known), len(p.waiting)} {
		p.hash.AddInt(n)
	}
	for campaign := range campaignCount {
		p.hash.AddInt(p.unplayed[campaign])
		p.hash.AddInt(p.orphaned[campaign])
	}
}

func (p *pipeline) forgetIDs(until int) {
	for len(p.knownByArrival) > 0 && p.knownByArrival[0].arrivedAt <= until {
		delete(p.known, p.knownByArrival[0].id)
		p.knownByArrival = p.knownByArrival[1:]
	}
}

func (p *pipeline) giveUp(until int) {
	for len(p.waitingByArrival) > 0 && p.waitingByArrival[0].arrivedAt <= until {
		first := p.waitingByArrival[0]
		p.waitingByArrival = p.waitingByArrival[1:]
		// It may have found its other half since.
		if p.waiting[first.bid] != first {
			continue
		}
		delete(p.waiting, first.bid)
		if _, ok := first.detail.(win); ok {
			p.unplayed[first.campaign]++
		} else {
			p.orphaned[first.campaign]++
		}
	}
}

func (p *pipeline) sumsOf(minute, campaign int) *sums {
	window := p.windows[minute]
	if window == nil {
		window = map[int]*sums{}
		p.windows[minute] = window
	}
	s := window[campaign]
	if s == nil {
		s = &sums{}
		window[campaign] = s
	}
	return s
}

func (p *pipeline) count(n *notice, s *sums) {
	switch d := n.detail.(type) {
	case win:
		s.wins++
		s.spendCents += d.priceCents
		p.join(n, s)
	case loss:
		s.losses[d.reason]++
	case play:
		s.plays++
		s.seconds += d.seconds
		p.join(n, s)
	}
}

func (p *pipeline) join(n *notice, s *sums) {
	if other := p.waiting[n.bid]; other != nil {
		if w, ok := other.detail.(win); ok && isPlay(n) {
			p.pair(other, n, w.priceCents, s)
			return
		}
		if w, ok := n.detail.(win); ok && isPlay(other) {
			p.pair(n, other, w.priceCents, s)
			return
		}
	}
	p.waiting[n.bid] = n
	p.waitingByArrival = append(p.waitingByArrival, n)
}

func isPlay(n *notice) bool {
	_, ok := n.detail.(play)
	return ok
}

func (p *pipeline) pair(won, played *notice, priceCents int, s *sums) {
	delete(p.waiting, won.bid)
	s.pairs++
	s.pairedCents += priceCents
	s.delayMs += played.at - won.at
}

func (p *pipeline) closeBefore(minute int) {
	if minute <= p.firstOpen {
		return
	}
	p.firstOpen = minute
	for _, m := range slices.Sorted(maps.Keys(p.windows)) {
		if m >= minute {
			break
		}
		p.hashWindow(m, p.windows[m])
		delete(p.windows, m)
	}
}

func (p *pipeline) hashWindow(minute int, window map[int]*sums) {
	p.hash.AddInt(minute)
	p.hash.AddInt(len(window))
	for _, campaign := range slices.Sorted(maps.Keys(window)) {
		s := window[campaign]
		p.hash.AddInt(campaign)
		p.hash.AddInt(s.wins)
		p.hash.AddInt(s.spendCents)
		for _, count := range s.losses {
			p.hash.AddInt(count)
		}
		p.hash.AddInt(s.plays)
		p.hash.AddInt(s.seconds)
		p.hash.AddInt(s.pairs)
		p.hash.AddInt(s.pairedCents)
		p.hash.AddInt(s.delayMs)
	}
}

// --- The stream

func drawDelay(rng *lib.Rng) int {
	kind := rng.Below(100)
	if kind < 80 {
		return rng.Below(2000)
	}
	if kind < 97 {
		return rng.Below(60_000)
	}
	return rng.Below(900_000)
}

func makeStream() []notice {
	rng := lib.NewRng(63)
	var stream []notice
	send := func(n notice) {
		n.arrivedAt = n.at + drawDelay(rng)
		stream = append(stream, n)
		if rng.Below(20) != 0 {
			return
		}
		longest := 60_000
		if rng.Below(10) == 0 {
			longest = 1_200_000
		}
		n.arrivedAt += rng.Below(longest)
		stream = append(stream, n)
	}

	at := 0
	for b := range uint32(bidCount) {
		at += rng.Below(60)
		u := rng.Float()
		campaign := int(u * u * campaignCount)
		bid := fmt.Sprintf("%08x", b*0x9e3779b1)
		wins := rng.Below(100) < 35
		var plays bool
		if wins {
			send(notice{id: bid + "-win", bid: bid, campaign: campaign, at: at, detail: win{100 + rng.Below(900)}})
			plays = rng.Below(10) != 0
		} else {
			send(notice{id: bid + "-loss", bid: bid, campaign: campaign, at: at, detail: loss{rng.Below(reasonCount)}})
			plays = rng.Below(200) == 0
		}
		if !plays {
			continue
		}
		playedAt := at + 1000 + rng.Below(240_000)
		seconds := slotSeconds[rng.Below(len(slotSeconds))]
		send(notice{id: bid + "-play", bid: bid, campaign: campaign, at: playedAt, detail: play{seconds}})
	}
	// Stable, so notices that arrive together keep their order.
	slices.SortStableFunc(stream, func(a, b notice) int { return cmp.Compare(a.arrivedAt, b.arrivedAt) })
	return stream
}

func main() {
	stream := makeStream()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		first := rng.Below(len(stream) - noticesPerIteration)
		hash := lib.NewHash()
		p := newPipeline(hash, 30_000+rng.Below(90_000))
		notices := stream[first : first+noticesPerIteration]
		for n := range notices {
			p.process(&notices[n])
		}
		p.finish()
		return hash.Value()
	})
}
