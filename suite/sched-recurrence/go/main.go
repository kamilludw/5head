package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	minutesPerDay = 1440
	sunday        = 6
	march         = 3
	october       = 10
)

// monthIndex counts months from January of year 0, so that intervals can be added to them.
func monthIndex(year, month int) int {
	return year*12 + month - 1
}

// firstOfMonth returns the day number of the first of the month.
// Years start in March here, which puts the leap day last.
func firstOfMonth(index int) int {
	shifted := index - 2
	year := shifted / 12
	monthsSinceMarch := shifted % 12
	daysBeforeMonth := (153*monthsSinceMarch + 2) / 5
	return 365*year + year/4 - year/100 + year/400 + daysBeforeMonth - 719_468
}

// monthOf returns the month that a day is in; the inverse of firstOfMonth.
func monthOf(day int) int {
	shifted := day + 719_468
	era := shifted / 146_097
	dayOfEra := shifted % 146_097
	yearOfEra := (dayOfEra - dayOfEra/1460 + dayOfEra/36_524 - dayOfEra/146_096) / 365
	dayOfYear := dayOfEra - (365*yearOfEra + yearOfEra/4 - yearOfEra/100)
	monthsSinceMarch := (5*dayOfYear + 2) / 153
	return (era*400+yearOfEra)*12 + monthsSinceMarch + 2
}

// weekdayOf returns 0 for Monday.
func weekdayOf(day int) int {
	return (day + 3) % 7
}

func lastWeekdayOfMonth(month, weekday int) int {
	last := firstOfMonth(month+1) - 1
	return last - (weekdayOf(last)-weekday+7)%7
}

type zone struct {
	offset        int
	hasSummerTime bool
}

func isSummerTime(minute int) bool {
	year := monthOf(minute/minutesPerDay) / 12
	from := lastWeekdayOfMonth(monthIndex(year, march), sunday)*minutesPerDay + 60
	to := lastWeekdayOfMonth(monthIndex(year, october), sunday)*minutesPerDay + 60
	return from <= minute && minute < to
}

func (z zone) toUTC(localMinute int) int {
	standard := localMinute - z.offset
	if z.hasSummerTime && isSummerTime(standard-60) {
		return standard - 60
	}
	return standard
}

// pattern returns the days from first to last on which it falls, in order.
type pattern interface {
	matchingDays(first, last int) []int
}

type daily struct{ interval int }

func (p daily) matchingDays(first, last int) []int {
	var days []int
	for day := first; day <= last; day += p.interval {
		days = append(days, day)
	}
	return days
}

type weekly struct {
	interval int
	weekdays uint32 // bit 0 is Monday
}

func (p weekly) matchingDays(first, last int) []int {
	var days []int
	for monday := first - weekdayOf(first); monday <= last; monday += 7 * p.interval {
		for weekday := range 7 {
			day := monday + weekday
			if p.weekdays>>weekday&1 == 1 && day >= first && day <= last {
				days = append(days, day)
			}
		}
	}
	return days
}

type monthlyOnDay struct{ interval, day int }

func (p monthlyOnDay) matchingDays(first, last int) []int {
	return monthly(p.interval, first, last, func(month int) (int, bool) {
		day := firstOfMonth(month) + p.day - 1
		return day, day < firstOfMonth(month+1)
	})
}

// lastInMonth is the nth for the last weekday of its kind in the month.
const lastInMonth = 0

type monthlyOnWeekday struct{ interval, weekday, nth int }

func (p monthlyOnWeekday) matchingDays(first, last int) []int {
	return monthly(p.interval, first, last, func(month int) (int, bool) {
		if p.nth == lastInMonth {
			return lastWeekdayOfMonth(month, p.weekday), true
		}
		start := firstOfMonth(month)
		return start + (p.weekday-weekdayOf(start)+7)%7 + 7*(p.nth-1), true
	})
}

func monthly(interval, first, last int, dayIn func(month int) (int, bool)) []int {
	var days []int
	for month := monthOf(first); firstOfMonth(month) <= last; month += interval {
		if day, ok := dayIn(month); ok && day >= first && day <= last {
			days = append(days, day)
		}
	}
	return days
}

type rule struct {
	pattern  pattern
	firstDay int
	until    int // last day; 0 if it ends by count
	count    int // most occurrences; 0 if it ends by day
	excluded map[int]bool
	// Local minutes from midnight; to is above 1440 if the daypart ends the next day.
	from, to int
}

func (r *rule) occurrences(lastDay int) []int {
	if r.until != 0 {
		lastDay = min(r.until, lastDay)
	}
	days := r.pattern.matchingDays(r.firstDay, lastDay)
	if r.count != 0 {
		days = days[:min(r.count, len(days))]
	}
	return slices.DeleteFunc(days, func(day int) bool { return r.excluded[day] })
}

func drawPattern(rng *lib.Rng) pattern {
	switch rng.Below(4) {
	case 0:
		return daily{1 + rng.Below(3)}
	case 1:
		return weekly{interval: 1 + rng.Below(3), weekdays: 1 + uint32(rng.Below(127))}
	case 2:
		return monthlyOnDay{interval: 1 + rng.Below(2), day: 1 + rng.Below(31)}
	default:
		return monthlyOnWeekday{interval: 1 + rng.Below(2), weekday: rng.Below(7), nth: rng.Below(5)}
	}
}

func drawRule(rng *lib.Rng, newYear int) rule {
	r := rule{pattern: drawPattern(rng), firstDay: newYear + rng.Below(120), excluded: map[int]bool{}}
	if rng.Below(2) == 0 {
		r.until = r.firstDay + rng.Below(365)
	} else {
		r.count = 1 + rng.Below(200)
	}
	for range rng.Below(12) {
		r.excluded[r.firstDay+rng.Below(200)] = true
	}
	r.from = 15 * rng.Below(96)
	r.to = r.from + 15*(1+rng.Below(40))
	return r
}

func drawZone(rng *lib.Rng) zone {
	return zone{offset: 30 * (rng.Below(49) - 22), hasSummerTime: rng.Below(3) != 0}
}

type node struct{ due, bucket, previous, next int }

const (
	none      = -1
	levelBits = 6
	levelSize = 1 << levelBits
	levels    = 4
)

// timerWheel holds timers by id, from 0. Minutes are counted from the wheel's start.
type timerWheel struct {
	now   int
	nodes []node
	heads [levels * levelSize]int // first timer of each bucket, level by level
}

func newTimerWheel(count int) *timerWheel {
	w := &timerWheel{nodes: make([]node, count)}
	for id := range w.nodes {
		w.nodes[id] = node{due: 0, bucket: none, previous: none, next: none}
	}
	for bucket := range w.heads {
		w.heads[bucket] = none
	}
	return w
}

// schedule needs a timer that is not scheduled yet. One that is overdue fires in the next minute.
func (w *timerWheel) schedule(id, due int) {
	w.nodes[id].due = max(due, w.now+1)
	w.link(id)
}

// unschedule needs a timer that is scheduled.
func (w *timerWheel) unschedule(id int) {
	n := &w.nodes[id]
	if n.previous == none {
		w.heads[n.bucket] = n.next
	} else {
		w.nodes[n.previous].next = n.next
	}
	if n.next != none {
		w.nodes[n.next].previous = n.previous
	}
	n.bucket = none
}

// tick moves on by a minute and returns the timers that are due, in order. Call take before firing each.
func (w *timerWheel) tick() []int {
	w.now++
	for level := 1; level < levels && w.now%(1<<(level*levelBits)) == 0; level++ {
		w.cascade(level)
	}
	due := w.idsIn(w.now % levelSize)
	slices.Sort(due)
	return due
}

// take unschedules a due timer; false if firing an earlier one has already cancelled or postponed it.
func (w *timerWheel) take(id int) bool {
	if w.nodes[id].bucket != w.now%levelSize {
		return false
	}
	w.unschedule(id)
	return true
}

// cascade spreads the current bucket of a level over the levels below.
func (w *timerWheel) cascade(level int) {
	bucket := level*levelSize + w.now>>(level*levelBits)%levelSize
	ids := w.idsIn(bucket)
	w.heads[bucket] = none
	for _, id := range ids {
		w.link(id)
	}
}

func (w *timerWheel) idsIn(bucket int) []int {
	var ids []int
	for id := w.heads[bucket]; id != none; id = w.nodes[id].next {
		ids = append(ids, id)
	}
	return ids
}

func (w *timerWheel) link(id int) {
	n := &w.nodes[id]
	wait := n.due - w.now
	level := 0
	for wait >= 1<<((level+1)*levelBits) {
		level++
	}
	n.bucket = level*levelSize + n.due>>(level*levelBits)%levelSize
	n.previous = none
	n.next = w.heads[n.bucket]
	if n.next != none {
		w.nodes[n.next].previous = id
	}
	w.heads[n.bucket] = id
}

type playState int

const (
	waiting playState = iota
	live
	ended
	cancelled
)

type play struct {
	rule       int
	state      playState
	start, end int
}

const (
	ruleCount    = 300
	zonesPerRule = 8
	daysBefore   = 2
	wheelDays    = 370
)

// planPlays returns every occurrence of ruleCount random rules, in minutes from daysBefore days before the year.
func planPlays(rng *lib.Rng, year int) []play {
	newYear := firstOfMonth(monthIndex(year, 1))
	lastDay := firstOfMonth(monthIndex(year+1, 1)) - 1
	epoch := (newYear - daysBefore) * minutesPerDay
	var plays []play
	for id := range ruleCount {
		r := drawRule(rng, newYear)
		days := r.occurrences(lastDay)
		for range zonesPerRule {
			z := drawZone(rng)
			for _, day := range days {
				midnight := day * minutesPerDay
				start := z.toUTC(midnight+r.from) - epoch
				end := z.toUTC(midnight+r.to) - epoch
				plays = append(plays, play{rule: id, state: waiting, start: start, end: end})
			}
		}
	}
	return plays
}

// playout starts and ends plays as the wheel's timers fire; a play's timer has the play's index as id.
type playout struct {
	plays                []play
	wheel                *timerWheel
	live                 [ruleCount]int
	cancelled, postponed int
}

func newPlayout(plays []play) *playout {
	p := &playout{plays: plays, wheel: newTimerWheel(len(plays))}
	for id := range plays {
		p.wheel.schedule(id, plays[id].start)
	}
	return p
}

// fire starts or ends the play; true if it started.
func (p *playout) fire(id int) bool {
	play := &p.plays[id]
	if play.state == live {
		play.state = ended
		p.live[play.rule]--
		return false
	}
	play.state = live
	p.live[play.rule]++
	p.wheel.schedule(id, play.end)
	return true
}

func (p *playout) cancel(id int) {
	play := &p.plays[id]
	if play.state == ended || play.state == cancelled {
		return
	}
	if play.state == live {
		p.live[play.rule]--
	}
	play.state = cancelled
	p.wheel.unschedule(id)
	p.cancelled++
}

func (p *playout) postpone(id, minutes int) {
	play := &p.plays[id]
	if play.state != waiting {
		return
	}
	play.start += minutes
	play.end += minutes
	p.wheel.unschedule(id)
	p.wheel.schedule(id, play.start)
	p.postponed++
}

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		plays := planPlays(rng, 2026+rng.Below(4))
		p := newPlayout(plays)
		for range wheelDays * minutesPerDay {
			for _, id := range p.wheel.tick() {
				if !p.wheel.take(id) {
					continue
				}
				started := p.fire(id)
				hash.AddInt(p.wheel.now)
				hash.AddInt(id)
				hash.AddInt(p.live[plays[id].rule])
				if !started {
					continue
				}
				switch rng.Below(16) {
				case 0:
					p.cancel(rng.Below(len(plays)))
				case 1:
					p.postpone(rng.Below(len(plays)), 1+rng.Below(4320))
				}
			}
		}
		for _, n := range []int{len(plays), p.cancelled, p.postponed} {
			hash.AddInt(n)
		}
		return hash.Value()
	})
}
