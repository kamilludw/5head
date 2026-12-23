package main

import (
	"fmt"
	"maps"
	"slices"
	"strings"
	"sync"

	lib "fivehead/lib/go"
)

const (
	screenCount   = 5000
	campaignCount = 400
	logBlocks     = 600
	blockLines    = 500
	roundBlocks   = 240
	enrichers     = 2
	queue         = 4
)

func campaignName(n int) string { return fmt.Sprintf("cmp-%03d", n) }

func sign(screen, campaign string, time, shownMs int) uint32 {
	hash := lib.NewHash()
	hash.AddString(screen)
	hash.AddString(campaign)
	hash.AddInt(time)
	hash.AddInt(shownMs)
	return hash.Value()
}

func formatSignature(signature uint32) string { return fmt.Sprintf("%08x", signature) }

// makeLog returns blocks of lines, as text.
func makeLog(screens []lib.Screen) []string {
	rng := lib.NewRng(3)
	time := 1_790_000_000
	makeLine := func() string {
		time += rng.Below(6)
		u := rng.Float()
		screen := screens[int(u*u*screenCount)].Code
		campaign := campaignName(rng.Below(campaignCount))
		shownMs := 1000 + rng.Below(14_000)
		status := "ok"
		if rng.Below(50) == 0 {
			status = "failed"
		}
		damage := rng.Below(60)
		if damage == 2 {
			screen = "SCR-999999"
		}
		signature := sign(screen, campaign, time, shownMs)
		if damage == 1 {
			signature ^= 1
		}
		line := fmt.Sprintf("%d|%s|%s|%d|%s|%s", time, screen, campaign, shownMs, status, formatSignature(signature))
		if damage == 0 {
			return line[:rng.Below(len(line))]
		}
		return line
	}
	blocks := make([]string, logBlocks)
	for b := range blocks {
		lines := make([]string, blockLines)
		for n := range lines {
			lines[n] = makeLine()
		}
		blocks[b] = strings.Join(lines, "\n")
	}
	return blocks
}

func runPipeline(log []string, tables *tables, firstBlock int) *totals {
	parsed := make([]chan batch[play], enrichers)
	enriched := make(chan batch[enrichedPlay], queue)
	var enriching sync.WaitGroup
	for e := range parsed {
		parsed[e] = make(chan batch[play], queue)
		enriching.Go(func() {
			for b := range parsed[e] {
				enriched <- tables.enrich(b)
			}
		})
	}
	go func() {
		for n := range roundBlocks {
			parsed[n%enrichers] <- parseBlock(log[firstBlock+n], firstBlock+n)
		}
		for _, plays := range parsed {
			close(plays)
		}
	}()
	answer := make(chan *totals)
	go func() {
		t := newTotals()
		for b := range enriched {
			t.add(b)
		}
		answer <- t
	}()
	enriching.Wait()
	close(enriched)
	return <-answer
}

func main() {
	screens := lib.MakePool(screenCount, 1)
	log := makeLog(screens)
	tables := newTables(screens)

	lib.Run(func(i int) uint32 {
		firstBlock := lib.NewRng(uint32(i)).Below(logBlocks - roundBlocks + 1)
		t := runPipeline(log, tables, firstBlock)

		hash := lib.NewHash()
		for _, n := range []int{t.unreadable, t.forged, t.unknown} {
			hash.AddInt(n)
		}
		for _, key := range slices.Sorted(maps.Keys(t.places)) {
			place := t.places[key]
			hash.AddString(key)
			for _, n := range []int{place.plays, place.qualified, place.impressions, place.revenueCents} {
				hash.AddInt(n)
			}
		}
		for _, name := range slices.Sorted(maps.Keys(t.campaigns)) {
			c := t.campaigns[name]
			hash.AddString(name)
			hash.AddString(c.advertiser)
			for _, n := range []int{c.plays, c.revenueCents, len(c.screens), c.last.id} {
				hash.AddInt(n)
			}
			hash.AddString(c.last.screen)
		}
		return hash.Value()
	})
}
