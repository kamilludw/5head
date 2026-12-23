package main

import (
	"cmp"
	"slices"

	lib "fivehead/lib/go"
)

const (
	randomFormulas  = 8
	randomVariables = 110
	randomClauses   = 468
	colourings      = 10
	screens         = 120
	creatives       = 3
	pairsInSight    = 276
	pigeons         = 8
	holes           = 7
	decisionLimit   = 20_000
)

// literal 2*v says that variable v is true, 2*v+1 that it is false.
type literal int

type clause []literal

type formula struct {
	variables int
	clauses   []clause
}

func isTrue(variable int) literal  { return literal(2 * variable) }
func isFalse(variable int) literal { return literal(2*variable + 1) }

func (l literal) negate() literal { return l ^ 1 }
func (l literal) variable() int   { return int(l >> 1) }

func drawRandomFormula(rng *lib.Rng) formula {
	clauses := make([]clause, randomClauses)
	for n := range clauses {
		c := make(clause, 0, 3)
		for len(c) < 3 {
			variable := rng.Below(randomVariables)
			if slices.ContainsFunc(c, func(l literal) bool { return l.variable() == variable }) {
				continue
			}
			if rng.Below(2) == 0 {
				c = append(c, isTrue(variable))
			} else {
				c = append(c, isFalse(variable))
			}
		}
		clauses[n] = c
	}
	return formula{randomVariables, clauses}
}

// drawColouring says that screens in sight of each other must not show the same creative.
func drawColouring(rng *lib.Rng) formula {
	shows := func(screen, creative int) int { return creatives*screen + creative }
	clauses := []clause{{isTrue(shows(0, 0))}}
	for screen := range screens {
		c := make(clause, creatives)
		for creative := range c {
			c[creative] = isTrue(shows(screen, creative))
		}
		clauses = append(clauses, c)
	}
	for range pairsInSight {
		a := rng.Below(screens)
		b := (a + 1 + rng.Below(screens-1)) % screens
		for creative := range creatives {
			clauses = append(clauses, clause{isFalse(shows(a, creative)), isFalse(shows(b, creative))})
		}
	}
	return formula{screens * creatives, clauses}
}

// drawPigeonhole has one creative more than there are slots; no two may share one.
func drawPigeonhole(rng *lib.Rng) formula {
	variables := make([]int, pigeons*holes)
	for v := range variables {
		variables[v] = v
	}
	for k := len(variables) - 1; k > 0; k-- {
		other := rng.Below(k + 1)
		variables[k], variables[other] = variables[other], variables[k]
	}
	takes := func(pigeon, hole int) int { return variables[holes*pigeon+hole] }
	var clauses []clause
	for pigeon := range pigeons {
		c := make(clause, holes)
		for hole := range c {
			c[hole] = isTrue(takes(pigeon, hole))
		}
		clauses = append(clauses, c)
	}
	for hole := range holes {
		for a := range pigeons {
			for b := a + 1; b < pigeons; b++ {
				clauses = append(clauses, clause{isFalse(takes(a, hole)), isFalse(takes(b, hole))})
			}
		}
	}
	return formula{len(variables), clauses}
}

type outcome int

const (
	holds outcome = iota
	cannotHold
	gaveUp
)

// visit is what became of a clause when one of its watched literals turned false.
type visit int

const (
	moved visit = iota
	kept
	conflict
)

type value int8

const (
	unset value = iota
	yes
	no
)

type decision struct {
	mark   int  // the length of the trail before it
	turned bool // whether the other value has failed already
}

type solver struct {
	decisions, propagated, conflicts int

	values  []value // per literal
	clauses []clause
	watches [][]int   // per literal, the clauses that have it in one of their first two places
	trail   []literal // the literals set, in order
	done    int       // how much of the trail has been propagated
	open    []decision
	// preferences is the literal to try first for each variable, in the order in which they are decided.
	preferences []literal
}

func newSolver(f formula) *solver {
	s := &solver{
		values:      make([]value, 2*f.variables),
		clauses:     make([]clause, len(f.clauses)),
		watches:     make([][]int, 2*f.variables),
		preferences: make([]literal, f.variables),
	}
	points := make([]int, 2*f.variables)
	for n, c := range f.clauses {
		s.clauses[n] = slices.Clone(c)
		for _, l := range c {
			points[l] += 64 >> len(c)
		}
		if len(c) < 2 {
			continue
		}
		s.watches[c[0]] = append(s.watches[c[0]], n)
		s.watches[c[1]] = append(s.watches[c[1]], n)
	}
	for v := range s.preferences {
		s.preferences[v] = isTrue(v)
		if points[isFalse(v)] > points[isTrue(v)] {
			s.preferences[v] = isFalse(v)
		}
	}
	weight := func(l literal) int { return points[l] + points[l.negate()] }
	slices.SortFunc(s.preferences, func(a, b literal) int {
		return cmp.Or(cmp.Compare(weight(b), weight(a)), cmp.Compare(a, b))
	})
	return s
}

func (s *solver) solve() outcome {
	for _, c := range s.clauses {
		if len(c) != 1 || s.values[c[0]] == yes {
			continue
		}
		if s.values[c[0]] == no {
			return cannotHold
		}
		s.set(c[0])
	}
	for {
		for !s.propagate() {
			s.conflicts++
			if !s.turnLastDecision() {
				return cannotHold
			}
		}
		next := slices.IndexFunc(s.preferences, func(l literal) bool { return s.values[l] == unset })
		if next < 0 {
			return holds
		}
		if s.decisions == decisionLimit {
			return gaveUp
		}
		s.decisions++
		s.open = append(s.open, decision{mark: len(s.trail)})
		s.set(s.preferences[next])
	}
}

func (s *solver) set(l literal) {
	s.values[l] = yes
	s.values[l.negate()] = no
	s.trail = append(s.trail, l)
}

// propagate sets all that follows from the trail; false on a conflict.
func (s *solver) propagate() bool {
	for s.done < len(s.trail) {
		falseLiteral := s.trail[s.done].negate()
		s.done++
		// Nothing joins this list on the way: a clause only moves to a literal that is not false.
		watchers := s.watches[falseLiteral]
		staying := watchers[:0]
		stopped := false
		for _, c := range watchers {
			result := kept
			if !stopped {
				result = s.visit(c, falseLiteral)
			}
			if result == moved {
				continue
			}
			stopped = stopped || result == conflict
			staying = append(staying, c)
		}
		s.watches[falseLiteral] = staying
		if stopped {
			return false
		}
	}
	return true
}

func (s *solver) visit(n int, falseLiteral literal) visit {
	c := s.clauses[n]
	if c[0] == falseLiteral {
		c[0], c[1] = c[1], c[0]
	}
	first := c[0]
	if s.values[first] == yes {
		return kept
	}
	for k := 2; k < len(c); k++ {
		l := c[k]
		if s.values[l] == no {
			continue
		}
		c[1], c[k] = l, falseLiteral
		s.watches[l] = append(s.watches[l], n)
		return moved
	}
	if s.values[first] == no {
		return conflict
	}
	s.propagated++
	s.set(first)
	return kept
}

// turnLastDecision goes back to the last decision with a value left to try, and tries it; false if there is none.
func (s *solver) turnLastDecision() bool {
	for len(s.open) > 0 {
		last := s.open[len(s.open)-1]
		s.open = s.open[:len(s.open)-1]
		decided := s.trail[last.mark]
		for _, l := range s.trail[last.mark:] {
			s.values[l] = unset
			s.values[l.negate()] = unset
		}
		s.trail = s.trail[:last.mark]
		s.done = last.mark
		if last.turned {
			continue
		}
		s.open = append(s.open, decision{last.mark, true})
		s.set(decided.negate())
		return true
	}
	return false
}

func hashSolution(hash *lib.Hash, f formula) {
	s := newSolver(f)
	result := s.solve()
	hash.AddInt(int(result))
	for _, count := range []int{s.decisions, s.propagated, s.conflicts} {
		hash.AddInt(count)
	}
	if result != holds {
		return
	}
	satisfied := 0
	for _, c := range f.clauses {
		if slices.ContainsFunc(c, func(l literal) bool { return s.values[l] == yes }) {
			satisfied++
		}
	}
	hash.AddInt(satisfied)
	for v := range f.variables {
		bit := 0
		if s.values[isTrue(v)] == yes {
			bit = 1
		}
		hash.AddInt(bit)
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range randomFormulas {
			hashSolution(hash, drawRandomFormula(rng))
		}
		for range colourings {
			hashSolution(hash, drawColouring(rng))
		}
		hashSolution(hash, drawPigeonhole(rng))
		return hash.Value()
	})
}
