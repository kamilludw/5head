package main

import (
	"cmp"
	"fmt"
	"slices"
	"sort"

	lib "fivehead/lib/go"
)

const (
	setupEvents   = 400_000
	snapshotEvery = 40_000
	newEvents     = 2000
	replays       = 30
	topAccounts   = 5
	samples       = 100
)

// event is one of the kinds below.
type event interface{ isEvent() }

type (
	accountOpened struct {
		account     int
		name        string
		creditCents int
	}
	campaignCreated struct {
		campaign, account int
		name              string
		budgetCents       int
	}
	deposited   struct{ account, cents int }
	paused      struct{ campaign int }
	resumed     struct{ campaign int }
	budgetMoved struct{ from, to, cents int }
	refunded    struct{ campaign, cents int }
	played      struct{ campaign, screen, cents, impressions int }
)

func (accountOpened) isEvent()   {}
func (campaignCreated) isEvent() {}
func (deposited) isEvent()       {}
func (paused) isEvent()          {}
func (resumed) isEvent()         {}
func (budgetMoved) isEvent()     {}
func (refunded) isEvent()        {}
func (played) isEvent()          {}

type logEntry struct {
	at    int // in seconds
	event event
}

type account struct {
	id           int
	name         string
	creditCents  int
	balanceCents int
	spentCents   int
	campaigns    []int
}

type campaign struct {
	id, account   int
	name          string
	budgetCents   int
	spentCents    int
	impressions   int
	plays         int
	refused       int
	lastPlayAt    int
	lastScreen    int
	pausedAt      int // 0 if it is not paused; no event has that time
	pausedSeconds int
}

type state struct {
	accounts  map[int]*account
	campaigns map[int]*campaign
	ignored   int
}

func newState() *state {
	return &state{accounts: map[int]*account{}, campaigns: map[int]*campaign{}}
}

func (s *state) copy() *state {
	accounts := make(map[int]*account, len(s.accounts))
	for id, a := range s.accounts {
		copied := *a
		copied.campaigns = slices.Clone(a.campaigns)
		accounts[id] = &copied
	}
	campaigns := make(map[int]*campaign, len(s.campaigns))
	for id, c := range s.campaigns {
		copied := *c
		campaigns[id] = &copied
	}
	return &state{accounts, campaigns, s.ignored}
}

func (s *state) apply(entry logEntry) {
	switch e := entry.event.(type) {
	case accountOpened:
		s.accounts[e.account] = &account{id: e.account, name: e.name, creditCents: e.creditCents}
	case campaignCreated:
		s.campaigns[e.campaign] = &campaign{id: e.campaign, account: e.account, name: e.name, budgetCents: e.budgetCents}
		owner := s.accounts[e.account]
		owner.campaigns = append(owner.campaigns, e.campaign)
	case deposited:
		s.accounts[e.account].balanceCents += e.cents
	case paused:
		c := s.campaigns[e.campaign]
		if c.pausedAt != 0 {
			s.ignored++
			return
		}
		c.pausedAt = entry.at
	case resumed:
		c := s.campaigns[e.campaign]
		if c.pausedAt == 0 {
			s.ignored++
			return
		}
		c.pausedSeconds += entry.at - c.pausedAt
		c.pausedAt = 0
	case budgetMoved:
		from := s.campaigns[e.from]
		cents := min(e.cents, from.budgetCents-from.spentCents)
		from.budgetCents -= cents
		s.campaigns[e.to].budgetCents += cents
	case refunded:
		c := s.campaigns[e.campaign]
		owner := s.accounts[c.account]
		cents := min(e.cents, c.spentCents)
		c.spentCents -= cents
		owner.spentCents -= cents
		owner.balanceCents += cents
	case played:
		c := s.campaigns[e.campaign]
		owner := s.accounts[c.account]
		isOverBudget := c.spentCents+e.cents > c.budgetCents
		if c.pausedAt != 0 || isOverBudget || owner.balanceCents-e.cents < -owner.creditCents {
			c.refused++
			return
		}
		c.spentCents += e.cents
		c.impressions += e.impressions
		c.plays++
		c.lastPlayAt = entry.at
		c.lastScreen = e.screen
		owner.spentCents += e.cents
		owner.balanceCents -= e.cents
	}
}

// snapshot is the state after the first events events.
type snapshot struct {
	events int
	state  *state
}

type eventStore struct {
	live      *state
	log       []logEntry
	snapshots []snapshot
}

func newEventStore() *eventStore {
	return &eventStore{live: newState(), snapshots: []snapshot{{0, newState()}}}
}

func (s *eventStore) lastAt() int {
	if len(s.log) == 0 {
		return 0
	}
	return s.log[len(s.log)-1].at
}

func (s *eventStore) append(entry logEntry) {
	s.log = append(s.log, entry)
	s.live.apply(entry)
	if len(s.log)%snapshotEvery == 0 {
		s.snapshots = append(s.snapshots, snapshot{len(s.log), s.live.copy()})
	}
}

func (s *eventStore) stateAt(time int) *state {
	end := sort.Search(len(s.log), func(n int) bool { return s.log[n].at > time })
	next := sort.Search(len(s.snapshots), func(n int) bool { return s.snapshots[n].events > end })
	from := s.snapshots[next-1]
	result := from.state.copy()
	for _, entry := range s.log[from.events:end] {
		result.apply(entry)
	}
	return result
}

func openAccount(rng *lib.Rng, s *state) event {
	id := len(s.accounts) + 1
	return accountOpened{id, fmt.Sprintf("account %d", id), rng.Below(50_000)}
}

func createCampaign(rng *lib.Rng, s *state) event {
	id := len(s.campaigns) + 1
	owner := 1 + rng.Below(len(s.accounts))
	return campaignCreated{id, owner, fmt.Sprintf("campaign %d", id), 2000 + rng.Below(10_000)}
}

func drawEvent(rng *lib.Rng, s *state) event {
	k := rng.Below(1000)
	switch {
	case k < 5:
		return openAccount(rng, s)
	case k < 30:
		return createCampaign(rng, s)
	case k < 70:
		id := 1 + rng.Below(len(s.accounts))
		return deposited{id, 1000 + rng.Below(6000)}
	}
	id := 1 + rng.Below(len(s.campaigns))
	switch {
	case k < 80:
		return paused{id}
	case k < 100:
		return resumed{id}
	case k < 120:
		siblings := s.accounts[s.campaigns[id].account].campaigns
		to := siblings[rng.Below(len(siblings))]
		return budgetMoved{id, to, 1 + rng.Below(3000)}
	case k < 140:
		return refunded{id, 1 + rng.Below(500)}
	}
	screen := 1 + rng.Below(100_000)
	cents := 1 + rng.Below(300)
	return played{id, screen, cents, 1 + rng.Below(200)}
}

func (s *eventStore) appendNext(rng *lib.Rng, draw func(*lib.Rng, *state) event) {
	at := s.lastAt() + 1 + rng.Below(20)
	s.append(logEntry{at, draw(rng, s.live)})
}

func hashState(hash *lib.Hash, s *state, rng *lib.Rng) {
	accounts := make([]*account, 0, len(s.accounts))
	var balance, spent int
	for _, a := range s.accounts {
		accounts = append(accounts, a)
		balance += a.balanceCents
		spent += a.spentCents
	}
	var budget, impressions, plays, refused, pausedSeconds int
	for _, c := range s.campaigns {
		budget += c.budgetCents
		impressions += c.impressions
		plays += c.plays
		refused += c.refused
		pausedSeconds += c.pausedSeconds
	}
	for _, n := range []int{len(accounts), len(s.campaigns), s.ignored, balance, spent, budget, impressions, plays, refused, pausedSeconds} {
		hash.AddInt(n)
	}

	slices.SortFunc(accounts, func(a, b *account) int {
		return cmp.Or(cmp.Compare(b.spentCents, a.spentCents), cmp.Compare(a.id, b.id))
	})
	for _, a := range accounts[:min(len(accounts), topAccounts)] {
		hash.AddInt(a.id)
		hash.AddString(a.name)
		hash.AddInt(a.spentCents)
		hash.AddInt(len(a.campaigns))
	}
	if len(s.campaigns) == 0 {
		return
	}
	for range samples {
		hashCampaign(hash, s.campaigns[1+rng.Below(len(s.campaigns))])
	}
}

func hashCampaign(hash *lib.Hash, c *campaign) {
	hash.AddInt(c.id)
	hash.AddInt(c.account)
	hash.AddString(c.name)
	for _, n := range []int{c.budgetCents, c.spentCents, c.impressions, c.plays, c.refused} {
		hash.AddInt(n)
	}
	for _, n := range []int{c.lastPlayAt, c.lastScreen, c.pausedAt, c.pausedSeconds} {
		hash.AddInt(n)
	}
}

func main() {
	store := newEventStore()
	setupRng := lib.NewRng(1)
	store.appendNext(setupRng, openAccount)
	store.appendNext(setupRng, createCampaign)
	for range setupEvents - 2 {
		store.appendNext(setupRng, drawEvent)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 10))
		hash := lib.NewHash()
		for range newEvents {
			store.appendNext(rng, drawEvent)
		}
		for range replays {
			time := rng.Below(store.lastAt() + 1)
			hashState(hash, store.stateAt(time), rng)
		}
		return hash.Value()
	})
}
