package main

import (
	"math"
	"slices"

	lib "fivehead/lib/go"
)

const (
	programmes    = 36
	campaignCount = 10
	screens       = 24
	stations      = 8 // the first screens are at stations
	pivotLimit    = 5_000
	// epsilon: what is nearer to 0 than this counts as 0.
	epsilon         = 1e-9
	infeasibleAbove = 1e-7
	none            = -1
)

type relation int

const (
	atMost relation = iota
	atLeast
	equal
)

// constraint compares a sum of variables times coefficients with a limit of at least 0.
type constraint struct {
	coefficients []float64
	relation     relation
	limit        float64
}

// programme asks to maximise the objective over variables of at least 0.
type programme struct {
	objective   []float64
	constraints []constraint
}

type pair struct {
	campaign, screen int
	attention, price float64
}

type campaign struct{ goal, stationShare, budgetFactor float64 }

func drawProgramme(rng *lib.Rng) *programme {
	capacities := make([]float64, screens)
	for s := range capacities {
		capacities[s] = 20 + float64(60*rng.Float())
	}
	campaigns := make([]campaign, campaignCount)
	var pairs []pair
	for c := range campaigns {
		campaigns[c].goal = 30 + float64(90*rng.Float())
		campaigns[c].stationShare = 0.1 + float64(0.3*rng.Float())
		campaigns[c].budgetFactor = 0.8 + float64(0.3*rng.Float())
		for s := range screens {
			if rng.Below(100) >= 45 {
				continue
			}
			attention := 1 + float64(9*rng.Float())
			pairs = append(pairs, pair{c, s, attention, 2 + float64(8*rng.Float())})
		}
	}

	sumOver := func(coefficient func(p *pair) float64) []float64 {
		coefficients := make([]float64, len(pairs))
		for n := range pairs {
			coefficients[n] = coefficient(&pairs[n])
		}
		return coefficients
	}
	oneIf := func(condition bool) float64 {
		if condition {
			return 1
		}
		return 0
	}
	p := &programme{objective: sumOver(func(p *pair) float64 { return p.attention })}
	for s, capacity := range capacities {
		onScreen := sumOver(func(p *pair) float64 { return oneIf(p.screen == s) })
		p.constraints = append(p.constraints, constraint{onScreen, atMost, capacity})
	}
	for c, own := range campaigns {
		priceSum, count := 0.0, 0
		for _, p := range pairs {
			if p.campaign == c {
				priceSum += p.price
				count++
			}
		}
		budget := own.budgetFactor * own.goal * priceSum / float64(max(1, count))
		all := sumOver(func(p *pair) float64 { return oneIf(p.campaign == c) })
		atStations := sumOver(func(p *pair) float64 { return oneIf(p.campaign == c && p.screen < stations) })
		costs := sumOver(func(p *pair) float64 {
			if p.campaign == c {
				return p.price
			}
			return 0
		})
		p.constraints = append(p.constraints,
			constraint{all, equal, own.goal},
			constraint{atStations, atLeast, float64(own.stationShare * own.goal)},
			constraint{costs, atMost, budget})
	}
	return p
}

type outcome int

const (
	optimal outcome = iota
	infeasible
	unbounded
	gaveUp
)

// tableau has the limits in column 0, then the variables, the slacks and the artificials.
type tableau struct {
	pivots          int
	gains           []float64 // what the objective gains per unit of each column; column 0 is minus its value
	rows            [][]float64
	basis           []int // the column of the basic variable of each row
	objective       []float64
	firstArtificial int
	width           int
}

func newTableau(p *programme) *tableau {
	slacks, artificials := 0, 0
	for _, c := range p.constraints {
		if c.relation != equal {
			slacks++
		}
		if c.relation != atMost {
			artificials++
		}
	}
	t := &tableau{objective: p.objective, firstArtificial: 1 + len(p.objective) + slacks}
	t.width = t.firstArtificial + artificials
	slack, artificial := 1+len(p.objective), t.firstArtificial
	for _, c := range p.constraints {
		row := make([]float64, t.width)
		row[0] = c.limit
		copy(row[1:], c.coefficients)
		if c.relation == atMost {
			t.basis = append(t.basis, slack)
			row[slack] = 1
		} else {
			t.basis = append(t.basis, artificial)
			row[artificial] = 1
			artificial++
		}
		if c.relation == atLeast {
			row[slack] = -1
		}
		if c.relation != equal {
			slack++
		}
		t.rows = append(t.rows, row)
	}
	return t
}

func (t *tableau) solve() outcome {
	shortfall := make([]float64, t.width)
	for column := t.firstArtificial; column < t.width; column++ {
		shortfall[column] = -1
	}
	if feasible := t.maximise(shortfall); feasible != optimal {
		return feasible
	}
	if t.gains[0] > infeasibleAbove {
		return infeasible
	}
	t.dropArtificials()
	costs := make([]float64, t.width)
	copy(costs[1:], t.objective)
	return t.maximise(costs)
}

// solution returns the value of each variable of the programme.
func (t *tableau) solution() []float64 {
	values := make([]float64, len(t.objective))
	for r, column := range t.basis {
		if column <= len(values) {
			values[column-1] = t.rows[r][0]
		}
	}
	return values
}

func (t *tableau) maximise(costs []float64) outcome {
	t.gains = slices.Clone(costs[:len(t.rows[0])])
	for r, row := range t.rows {
		subtractMultiple(t.gains, costs[t.basis[r]], row)
	}
	for {
		entering := slices.IndexFunc(t.gains[1:], func(gain float64) bool { return gain > epsilon }) + 1
		if entering == 0 {
			return optimal
		}
		leaving := t.leavingRow(entering)
		if leaving == none {
			return unbounded
		}
		if t.pivots == pivotLimit {
			return gaveUp
		}
		t.pivot(leaving, entering)
	}
}

func (t *tableau) leavingRow(entering int) int {
	leaving, smallest := none, math.Inf(1)
	for r, row := range t.rows {
		if row[entering] <= epsilon {
			continue
		}
		ratio := row[0] / row[entering]
		if ratio < smallest || ratio == smallest && t.basis[r] < t.basis[leaving] {
			leaving, smallest = r, ratio
		}
	}
	return leaving
}

func (t *tableau) pivot(r, column int) {
	pivotRow := t.rows[r]
	element := pivotRow[column]
	for j := range pivotRow {
		pivotRow[j] /= element
	}
	for other, row := range t.rows {
		if other != r {
			subtractMultiple(row, row[column], pivotRow)
		}
	}
	subtractMultiple(t.gains, t.gains[column], pivotRow)
	t.basis[r] = column
	t.pivots++
}

func (t *tableau) dropArtificials() {
	for r, row := range t.rows {
		if t.basis[r] < t.firstArtificial {
			continue
		}
		others := row[1:t.firstArtificial]
		if j := slices.IndexFunc(others, func(element float64) bool { return math.Abs(element) > epsilon }); j >= 0 {
			t.pivot(r, j+1)
		}
	}
	for r, row := range t.rows {
		t.rows[r] = row[:t.firstArtificial]
	}
}

func subtractMultiple(row []float64, factor float64, other []float64) {
	if factor == 0 {
		return
	}
	for j := range row {
		row[j] -= float64(factor * other[j])
	}
}

func hashResult(hash *lib.Hash, p *programme) {
	t := newTableau(p)
	result := t.solve()
	addRounded := func(x float64) { hash.AddInt(int(math.Floor(float64(x*1e6) + 0.5))) }
	hash.AddInt(int(result))
	hash.AddInt(t.pivots)
	if result == infeasible {
		addRounded(t.gains[0])
	}
	if result != optimal {
		return
	}
	addRounded(-t.gains[0])
	for _, value := range t.solution() {
		addRounded(value)
	}
	// The rows of the screens come first, so their slacks do too.
	firstSlack := 1 + len(p.objective)
	for _, gain := range t.gains[firstSlack : firstSlack+screens] {
		addRounded(-gain)
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range programmes {
			hashResult(hash, drawProgramme(rng))
		}
		return hash.Value()
	})
}
