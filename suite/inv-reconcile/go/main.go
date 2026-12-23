package main

import (
	"cmp"
	"maps"
	"slices"

	lib "fivehead/lib/go"
)

const (
	screenCount          = 250
	creativeCount        = 2000
	creativesPerCampaign = 10
	rotationSize         = 12

	// How far a play may be from its booking, in seconds.
	tolerance = 90
	latest    = 1800
)

var slotSeconds = []int{10, 15, 20, 30}

type booking struct {
	id         int
	screen     string
	creative   int
	at         int
	priceCents int
}

type proof struct {
	id         int
	screen     string
	creative   int
	at         int
	receivedAt int
}

type day struct {
	bookings []*booking
	proofs   []*proof
}

type screenReport struct {
	matched, late, billedCents int
	drift                      int // sum over the matched plays
	missing                    []*booking
	extra                      []*proof
}

type campaignReport struct {
	matched, late, missing, bookedCents, billedCents int
}

// --- Matching

func dayOf(days map[string]*day, screen string) *day {
	d := days[screen]
	if d == nil {
		d = &day{}
		days[screen] = d
	}
	return d
}

func groupByScreen(bookings []booking, proofs []proof, asOf int) map[string]*day {
	days := map[string]*day{}
	for i := range bookings {
		b := &bookings[i]
		if b.at > asOf {
			break
		}
		d := dayOf(days, b.screen)
		d.bookings = append(d.bookings, b)
	}
	for i := range proofs {
		p := &proofs[i]
		if p.receivedAt > asOf {
			break
		}
		d := dayOf(days, p.screen)
		d.proofs = append(d.proofs, p)
	}
	for _, d := range days {
		slices.SortFunc(d.proofs, func(a, b *proof) int {
			return cmp.Or(cmp.Compare(a.at, b.at), cmp.Compare(a.id, b.id))
		})
	}
	return days
}

// claims holds the proof each booking claims, and which proofs are taken.
type claims struct {
	day    *day
	proofs []*proof
	taken  []bool
}

// claim gives every booking still without a proof the first free one played least to most seconds after its time.
func (c *claims) claim(least, most int) {
	proofs := c.day.proofs
	from := 0
	for i, b := range c.day.bookings {
		for from < len(proofs) && proofs[from].at < b.at+least {
			from++
		}
		if c.proofs[i] != nil {
			continue
		}
		for j := from; j < len(proofs) && proofs[j].at <= b.at+most; j++ {
			if c.taken[j] || proofs[j].creative != b.creative {
				continue
			}
			c.taken[j] = true
			c.proofs[i] = proofs[j]
			break
		}
	}
}

func campaignOf(campaigns map[int]*campaignReport, creative int) *campaignReport {
	id := creative / creativesPerCampaign
	campaign := campaigns[id]
	if campaign == nil {
		campaign = &campaignReport{}
		campaigns[id] = campaign
	}
	return campaign
}

func reconcile(d *day, campaigns map[int]*campaignReport) screenReport {
	c := claims{d, make([]*proof, len(d.bookings)), make([]bool, len(d.proofs))}
	c.claim(-tolerance, tolerance)
	c.claim(tolerance+1, latest)

	var report screenReport
	for j, p := range d.proofs {
		if !c.taken[j] {
			report.extra = append(report.extra, p)
		}
	}
	for i, b := range d.bookings {
		campaign := campaignOf(campaigns, b.creative)
		campaign.bookedCents += b.priceCents
		p := c.proofs[i]
		if p == nil {
			campaign.missing++
			report.missing = append(report.missing, b)
			continue
		}
		drift := p.at - b.at
		billed := b.priceCents
		if drift > tolerance {
			billed /= 2
			campaign.late++
			report.late++
		} else {
			campaign.matched++
			report.matched++
			report.drift += drift
		}
		campaign.billedCents += billed
		report.billedCents += billed
	}
	return report
}

// --- Setup

type player struct {
	clockError   int
	sendsBatches bool
	rotation     [rotationSize]int
}

func drawPlayer(rng *lib.Rng) player {
	var p player
	if rng.Below(10) == 0 {
		p.clockError = rng.Below(121) - 60
	}
	p.sendsBatches = rng.Below(20) == 0
	for i := range p.rotation {
		p.rotation[i] = rng.Below(creativeCount)
	}
	return p
}

// drawPlay returns when a booking for at really plays, and whether it does.
func drawPlay(rng *lib.Rng, at int) (int, bool) {
	fate := rng.Below(100)
	if fate < 4 {
		return 0, false
	}
	if fate < 9 {
		return at + tolerance + 1 + rng.Below(2700), true
	}
	return at + rng.Below(61) - 20, true
}

type simulation struct {
	rng      *lib.Rng
	bookings []booking
	proofs   []proof
}

func (s *simulation) prove(screen string, p *player, creative, playedAt int) {
	delay := 120
	if p.sendsBatches {
		delay = 14_400
	}
	receivedAt := playedAt + s.rng.Below(delay)
	s.proofs = append(s.proofs, proof{len(s.proofs) + 1, screen, creative, playedAt + p.clockError, receivedAt})
}

func (s *simulation) run(screen *lib.Screen) {
	rng := s.rng
	p := drawPlayer(rng)
	at := screen.OpenHour*3600 + rng.Below(30)
	for at < screen.CloseHour*3600 {
		creative := p.rotation[rng.Below(rotationSize)]
		seconds := slotSeconds[rng.Below(len(slotSeconds))]
		s.bookings = append(s.bookings, booking{len(s.bookings) + 1, screen.Code, creative, at, 20 + rng.Below(180)})
		if playedAt, played := drawPlay(rng, at); played {
			s.prove(screen.Code, &p, creative, playedAt)
			if rng.Below(100) == 0 {
				s.prove(screen.Code, &p, creative, playedAt)
			}
		}
		if rng.Below(60) == 0 {
			unbooked := p.rotation[rng.Below(rotationSize)]
			s.prove(screen.Code, &p, unbooked, at+rng.Below(60))
		}
		at += seconds + rng.Below(60)
	}
}

func main() {
	s := simulation{rng: lib.NewRng(77)}
	pool := lib.MakePool(screenCount, 12)
	for i := range pool {
		s.run(&pool[i])
	}
	bookings, proofs := s.bookings, s.proofs
	slices.SortFunc(bookings, func(a, b booking) int {
		return cmp.Or(cmp.Compare(a.at, b.at), cmp.Compare(a.id, b.id))
	})
	slices.SortFunc(proofs, func(a, b proof) int {
		return cmp.Or(cmp.Compare(a.receivedAt, b.receivedAt), cmp.Compare(a.id, b.id))
	})

	lib.Run(func(i int) uint32 {
		asOf := 36_000 + lib.NewRng(uint32(i)).Below(57_600)
		days := groupByScreen(bookings, proofs, asOf)
		campaigns := map[int]*campaignReport{}
		hash := lib.NewHash()
		for _, code := range slices.Sorted(maps.Keys(days)) {
			report := reconcile(days[code], campaigns)
			hash.AddString(code)
			for _, n := range []int{report.matched, report.late, len(report.missing), len(report.extra), report.billedCents} {
				hash.AddInt(n)
			}
			meanDrift := 0.0
			if report.matched > 0 {
				meanDrift = float64(report.drift) / float64(report.matched)
			}
			hash.AddFloat(meanDrift)
			for _, b := range report.missing {
				hash.AddInt(b.id)
			}
			for _, p := range report.extra {
				hash.AddInt(p.id)
			}
		}
		for _, id := range slices.Sorted(maps.Keys(campaigns)) {
			c := campaigns[id]
			for _, n := range []int{id, c.matched, c.late, c.missing, c.bookedCents, c.billedCents} {
				hash.AddInt(n)
			}
		}
		return hash.Value()
	})
}
