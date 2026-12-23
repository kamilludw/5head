package main

import (
	"fmt"
	"slices"

	lib "fivehead/lib/go"
)

const (
	campaignCount = 200
	steps         = 40_000
	stepsPerHash  = 2000
	undoLimit     = 50
)

// Nothing below is changed once it is part of a state.

type creative struct {
	id, weight int
	approved   bool
}

type lineItem struct {
	id, bidCents, impressions int
	creatives                 []*creative
}

type campaign struct {
	id          int
	name        string
	budgetCents int
	paused      bool
	lineItems   []*lineItem
}

type state struct {
	revision  int
	campaigns []*campaign
}

func (c *creative) key() int { return c.id }
func (l *lineItem) key() int { return l.id }
func (c *campaign) key() int { return c.id }

type (
	campaignPath struct{ campaign int }
	lineItemPath struct {
		campaignPath
		lineItem int
	}
	creativePath struct {
		lineItemPath
		creative int
	}
)

func (campaignPath) isAction() {}

type action interface{ isAction() }

type (
	renameCampaign struct {
		campaignPath
		name string
	}
	setBudget struct {
		campaignPath
		budgetCents int
	}
	setPaused struct {
		campaignPath
		paused bool
	}
	addLineItem struct {
		campaignPath
		lineItem *lineItem
	}
	removeLineItem struct{ lineItemPath }
	setBid         struct {
		lineItemPath
		bidCents int
	}
	deliver struct {
		lineItemPath
		impressions int
	}
	addCreative struct {
		lineItemPath
		creative *creative
	}
	removeCreative struct{ creativePath }
	setWeight      struct {
		creativePath
		weight int
	}
	approve struct{ creativePath }
)

type entry interface {
	comparable
	key() int
}

// updateByID reports false, with the same list, if update returns the item it was given.
func updateByID[T entry](items []T, id int, update func(T) T) ([]T, bool) {
	at := slices.IndexFunc(items, func(item T) bool { return item.key() == id })
	if at == -1 {
		return items, false
	}
	next := update(items[at])
	if next == items[at] {
		return items, false
	}
	items = slices.Clone(items)
	items[at] = next
	return items, true
}

func removeByID[T entry](items []T, id int) []T {
	kept := make([]T, 0, len(items))
	for _, item := range items {
		if item.key() != id {
			kept = append(kept, item)
		}
	}
	return kept
}

func (c campaign) withLineItems(lineItems []*lineItem) *campaign {
	c.lineItems = lineItems
	return &c
}

func (l lineItem) withCreatives(creatives []*creative) *lineItem {
	l.creatives = creatives
	return &l
}

func updateCampaign(s *state, at campaignPath, update func(*campaign) *campaign) *state {
	campaigns, changed := updateByID(s.campaigns, at.campaign, update)
	if !changed {
		return s
	}
	return &state{s.revision + 1, campaigns}
}

func updateLineItem(s *state, at lineItemPath, update func(*lineItem) *lineItem) *state {
	return updateCampaign(s, at.campaignPath, func(c *campaign) *campaign {
		lineItems, changed := updateByID(c.lineItems, at.lineItem, update)
		if !changed {
			return c
		}
		return c.withLineItems(lineItems)
	})
}

func updateCreative(s *state, at creativePath, update func(*creative) *creative) *state {
	return updateLineItem(s, at.lineItemPath, func(l *lineItem) *lineItem {
		creatives, changed := updateByID(l.creatives, at.creative, update)
		if !changed {
			return l
		}
		return l.withCreatives(creatives)
	})
}

// reduce returns the same state if the action has no effect.
func reduce(s *state, a action) *state {
	switch a := a.(type) {
	case renameCampaign:
		return updateCampaign(s, a.campaignPath, func(c *campaign) *campaign {
			next := *c
			next.name = a.name
			return &next
		})
	case setBudget:
		return updateCampaign(s, a.campaignPath, func(c *campaign) *campaign {
			next := *c
			next.budgetCents = a.budgetCents
			return &next
		})
	case setPaused:
		return updateCampaign(s, a.campaignPath, func(c *campaign) *campaign {
			if c.paused == a.paused {
				return c
			}
			next := *c
			next.paused = a.paused
			return &next
		})
	case addLineItem:
		return updateCampaign(s, a.campaignPath, func(c *campaign) *campaign {
			return c.withLineItems(slices.Concat(c.lineItems, []*lineItem{a.lineItem}))
		})
	case removeLineItem:
		return updateCampaign(s, a.campaignPath, func(c *campaign) *campaign {
			if len(c.lineItems) == 1 {
				return c
			}
			return c.withLineItems(removeByID(c.lineItems, a.lineItem))
		})
	case setBid:
		return updateLineItem(s, a.lineItemPath, func(l *lineItem) *lineItem {
			next := *l
			next.bidCents = a.bidCents
			return &next
		})
	case deliver:
		return updateLineItem(s, a.lineItemPath, func(l *lineItem) *lineItem {
			next := *l
			next.impressions += a.impressions
			return &next
		})
	case addCreative:
		return updateLineItem(s, a.lineItemPath, func(l *lineItem) *lineItem {
			return l.withCreatives(slices.Concat(l.creatives, []*creative{a.creative}))
		})
	case removeCreative:
		return updateLineItem(s, a.lineItemPath, func(l *lineItem) *lineItem {
			if len(l.creatives) == 1 {
				return l
			}
			return l.withCreatives(removeByID(l.creatives, a.creative))
		})
	case setWeight:
		return updateCreative(s, a.creativePath, func(c *creative) *creative {
			next := *c
			next.weight = a.weight
			return &next
		})
	case approve:
		return updateCreative(s, a.creativePath, func(c *creative) *creative {
			if c.approved {
				return c
			}
			next := *c
			next.approved = true
			return &next
		})
	}
	panic(fmt.Sprintf("unknown action %T", a))
}

type history struct {
	past    []*state // the oldest first
	present *state
	future  []*state // the next to redo last
}

func (h *history) dispatch(a action) {
	next := reduce(h.present, a)
	if next == h.present {
		return
	}
	h.past = append(h.past, h.present)
	if len(h.past) > undoLimit {
		h.past = slices.Delete(h.past, 0, 1)
	}
	h.present = next
	h.future = nil
}

func (h *history) undo() {
	if len(h.past) == 0 {
		return
	}
	last := len(h.past) - 1
	h.future = append(h.future, h.present)
	h.present = h.past[last]
	h.past = h.past[:last]
}

func (h *history) redo() {
	if len(h.future) == 0 {
		return
	}
	last := len(h.future) - 1
	h.past = append(h.past, h.present)
	h.present = h.future[last]
	h.future = h.future[:last]
}

type idSource struct{ last int }

func (s *idSource) next() int {
	s.last++
	return s.last
}

func drawFirstState(rng *lib.Rng, ids *idSource) *state {
	campaigns := make([]*campaign, campaignCount)
	for i := range campaigns {
		id := ids.next()
		c := &campaign{id: id, name: fmt.Sprintf("Campaign %d", id), budgetCents: 1000 * (1 + rng.Below(500))}
		c.lineItems = make([]*lineItem, 4+rng.Below(9))
		for j := range c.lineItems {
			l := &lineItem{id: ids.next(), bidCents: 100 + rng.Below(900)}
			l.creatives = make([]*creative, 1+rng.Below(6))
			for k := range l.creatives {
				weight := 1 + rng.Below(10)
				l.creatives[k] = &creative{ids.next(), weight, rng.Below(2) == 1}
			}
			c.lineItems[j] = l
		}
		campaigns[i] = c
	}
	return &state{0, campaigns}
}

func drawCreative(rng *lib.Rng, ids *idSource) *creative {
	return &creative{id: ids.next(), weight: 1 + rng.Below(10)}
}

func drawAction(rng *lib.Rng, s *state, ids *idSource) action {
	c := s.campaigns[rng.Below(len(s.campaigns))]
	l := c.lineItems[rng.Below(len(c.lineItems))]
	inCampaign := campaignPath{c.id}
	inLineItem := lineItemPath{inCampaign, l.id}
	at := creativePath{inLineItem, l.creatives[rng.Below(len(l.creatives))].id}
	switch rng.Below(11) {
	case 0:
		return renameCampaign{inCampaign, fmt.Sprintf("Campaign %d", rng.Below(1000))}
	case 1:
		return setBudget{inCampaign, 1000 * (1 + rng.Below(500))}
	case 2:
		return setPaused{inCampaign, rng.Below(2) == 1}
	case 3:
		added := &lineItem{id: ids.next(), bidCents: 100 + rng.Below(900)}
		added.creatives = []*creative{drawCreative(rng, ids)}
		return addLineItem{inCampaign, added}
	case 4:
		return removeLineItem{inLineItem}
	case 5:
		return setBid{inLineItem, 100 + rng.Below(900)}
	case 6:
		return deliver{inLineItem, 1 + rng.Below(1000)}
	case 7:
		return addCreative{inLineItem, drawCreative(rng, ids)}
	case 8:
		return removeCreative{at}
	case 9:
		return setWeight{at, 1 + rng.Below(10)}
	default:
		return approve{at}
	}
}

func hashState(hash *lib.Hash, s *state) {
	hash.AddInt(s.revision)
	for _, c := range s.campaigns {
		hash.AddInt(c.id)
		hash.AddString(c.name)
		hash.AddInt(c.budgetCents)
		paused := 0
		if c.paused {
			paused = 1
		}
		hash.AddInt(paused)
		hash.AddInt(len(c.lineItems))
		for _, l := range c.lineItems {
			hash.AddInt(l.id)
			hash.AddInt(l.bidCents)
			hash.AddInt(l.impressions)
			hash.AddInt(len(l.creatives))
			weights := 0
			for _, cr := range l.creatives {
				if cr.approved {
					weights += cr.weight
				}
			}
			hash.AddInt(weights)
		}
	}
}

func hashTotals(hash *lib.Hash, s *state) {
	budgetCents, impressions := 0, 0
	for _, c := range s.campaigns {
		budgetCents += c.budgetCents
		for _, l := range c.lineItems {
			impressions += l.impressions
		}
	}
	hash.AddInt(s.revision)
	hash.AddInt(budgetCents)
	hash.AddInt(impressions)
}

func main() {
	var setupIDs idSource
	first := drawFirstState(lib.NewRng(5), &setupIDs)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		ids := setupIDs
		h := &history{present: first}
		hash := lib.NewHash()
		for step := 1; step <= steps; step++ {
			if rng.Below(50) == 0 {
				undos := 1 + rng.Below(60)
				redos := rng.Below(undos + 1)
				for range undos {
					h.undo()
				}
				for range redos {
					h.redo()
				}
			} else {
				h.dispatch(drawAction(rng, h.present, &ids))
			}
			if step%stepsPerHash == 0 {
				hashState(hash, h.present)
			}
		}
		for _, s := range h.past {
			hashTotals(hash, s)
		}
		return hash.Value()
	})
}
