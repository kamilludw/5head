package main

import (
	"cmp"
	"fmt"
	"maps"
	"slices"
	"sync"

	lib "fivehead/lib/go"
)

const (
	recordCount = 240_000
	threads     = 4
	blockSize   = 40_000
)

type playRecord struct {
	id               int
	screen, campaign string
	priceCents       int
	impressions      int
	playedAt         int
}

type campaignTotals struct{ plays, impressions, revenueCents int }

func (t *campaignTotals) add(more campaignTotals) {
	t.plays += more.plays
	t.impressions += more.impressions
	t.revenueCents += more.revenueCents
}

type sortedBlock struct {
	records []*playRecord
	totals  map[string]*campaignTotals
}

func compareRecords(a, b *playRecord) int {
	return cmp.Or(cmp.Compare(b.priceCents, a.priceCents), cmp.Compare(a.playedAt, b.playedAt), cmp.Compare(a.id, b.id))
}

func addTotals(totals map[string]*campaignTotals, campaign string, more campaignTotals) {
	if sum, ok := totals[campaign]; ok {
		sum.add(more)
	} else {
		totals[campaign] = &more
	}
}

func makeRecords(rng *lib.Rng) []playRecord {
	records := make([]playRecord, recordCount)
	for n := range records {
		screen := fmt.Sprintf("SCR-%06d", rng.Below(20_000))
		u := rng.Float()
		records[n] = playRecord{
			id:          n + 1,
			screen:      screen,
			campaign:    fmt.Sprintf("cmp-%03d", int(u*u*500)),
			priceCents:  50 + rng.Below(2000),
			impressions: 1 + rng.Below(400),
			playedAt:    1_790_000_000 + rng.Below(604_800),
		}
	}
	return records
}

func sortBlock(block []playRecord) sortedBlock {
	records := make([]*playRecord, len(block))
	for i := range block {
		records[i] = &block[i]
	}
	slices.SortFunc(records, compareRecords)
	totals := map[string]*campaignTotals{}
	for _, r := range records {
		addTotals(totals, r.campaign, campaignTotals{1, r.impressions, r.priceCents})
	}
	return sortedBlock{records, totals}
}

func merge(blocks []sortedBlock) []*playRecord {
	var merged []*playRecord
	positions := make([]int, len(blocks))
	for {
		var first *playRecord
		from := 0
		for b, block := range blocks {
			if positions[b] == len(block.records) {
				continue
			}
			head := block.records[positions[b]]
			if first == nil || compareRecords(head, first) < 0 {
				first = head
				from = b
			}
		}
		if first == nil {
			return merged
		}
		merged = append(merged, first)
		positions[from]++
	}
}

func main() {
	records := makeRecords(lib.NewRng(1))

	lib.Run(func(i int) uint32 {
		start := lib.NewRng(uint32(i)).Below(recordCount - threads*blockSize + 1)
		blocks := make([]sortedBlock, threads)
		var wg sync.WaitGroup
		for t := range blocks {
			wg.Go(func() {
				from := start + t*blockSize
				blocks[t] = sortBlock(records[from : from+blockSize])
			})
		}
		wg.Wait()
		merged := merge(blocks)
		totals := map[string]*campaignTotals{}
		for _, block := range blocks {
			for campaign, sum := range block.totals {
				addTotals(totals, campaign, *sum)
			}
		}

		hash := lib.NewHash()
		for _, r := range merged {
			hash.AddInt(r.id)
		}
		for _, r := range merged[:1000] {
			hash.AddString(r.screen)
			hash.AddString(r.campaign)
		}
		for _, campaign := range slices.Sorted(maps.Keys(totals)) {
			sum := totals[campaign]
			hash.AddString(campaign)
			for _, n := range []int{sum.plays, sum.impressions, sum.revenueCents} {
				hash.AddInt(n)
			}
		}
		return hash.Value()
	})
}
