package main

import (
	"math"

	lib "fivehead/lib/go"
)

const (
	trainingRows    = 50_000
	rowCount        = 60_000
	epochs          = 4
	binCount        = 10
	tagCount        = 32
	numericFeatures = 2
	fieldFeatures   = 12_708
	firstTag        = 1 + fieldFeatures
	featureCount    = firstTag + tagCount + numericFeatures
)

// fieldSizes has the values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen.
var fieldSizes = []int{12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000}

func sigmoid(x float64) float64 { return 1 / (1 + lib.Exp(-x)) }

// sparseRows has the entries starts[r] to starts[r+1] in row r.
type sparseRows struct {
	starts   []int32
	features []int32
	values   []float64
	accepted []bool
}

func (r *sparseRows) add(feature int, value float64) {
	r.features = append(r.features, int32(feature))
	r.values = append(r.values, value)
}

func (r *sparseRows) entries(row int) ([]int32, []float64) {
	from, to := r.starts[row], r.starts[row+1]
	return r.features[from:to], r.values[from:to]
}

type model struct{ weights []float64 }

func (m *model) predict(rows *sparseRows, row int) float64 {
	features, values := rows.entries(row)
	score := 0.0
	for k, feature := range features {
		score += float64(m.weights[feature] * values[k])
	}
	return sigmoid(score)
}

func (m *model) learn(rows *sparseRows, row int, rate, decay float64) {
	slope := m.predict(rows, row)
	if rows.accepted[row] {
		slope--
	}
	features, values := rows.entries(row)
	for k, feature := range features {
		weight := m.weights[feature]
		m.weights[feature] = weight - float64(rate*(float64(slope*values[k])+float64(decay*weight)))
	}
}

func (r *sparseRows) drawEntries(rng *lib.Rng) {
	r.add(0, 1)
	first := 1
	for _, size := range fieldSizes {
		u := rng.Float()
		r.add(first+int(u*u*float64(size)), 1)
		first += size
	}
	start := rng.Below(tagCount)
	for k := range rng.Below(5) {
		r.add(firstTag+(start+7*k)%tagCount, 1)
	}
	for n := range numericFeatures {
		r.add(firstTag+tagCount+n, float64(rng.Float()*2)-1)
	}
}

func makeRows() *sparseRows {
	weightRng := lib.NewRng(1)
	hidden := make([]float64, featureCount)
	for f := range hidden {
		hidden[f] = (weightRng.Float() + weightRng.Float() + weightRng.Float() - 1.5) * 1.2
	}
	rng := lib.NewRng(2)
	rows := &sparseRows{starts: []int32{0}}
	truth := model{hidden}
	for row := range rowCount {
		rows.drawEntries(rng)
		rows.starts = append(rows.starts, int32(len(rows.features)))
		rows.accepted = append(rows.accepted, rng.Float() < truth.predict(rows, row))
	}
	return rows
}

func shuffle(order []int, rng *lib.Rng) {
	for k := len(order) - 1; k > 0; k-- {
		other := rng.Below(k + 1)
		order[k], order[other] = order[other], order[k]
	}
}

func evaluate(m *model, rows *sparseRows) (logLoss float64, right int) {
	loss := 0.0
	for row := trainingRows; row < rowCount; row++ {
		p := m.predict(rows, row)
		accepted := rows.accepted[row]
		if accepted {
			loss -= lib.Ln(max(p, 1e-15))
		} else {
			loss -= lib.Ln(max(1-p, 1e-15))
		}
		if (p >= 0.5) == accepted {
			right++
		}
	}
	return loss / (rowCount - trainingRows), right
}

type bin struct {
	rows, accepted int
	predicted      float64
}

func calibrate(m *model, rows *sparseRows) [binCount]bin {
	var bins [binCount]bin
	for row := trainingRows; row < rowCount; row++ {
		p := m.predict(rows, row)
		b := &bins[min(binCount-1, int(math.Floor(p*binCount)))]
		b.rows++
		if rows.accepted[row] {
			b.accepted++
		}
		b.predicted += p
	}
	return bins
}

func main() {
	rows := makeRows()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		startRate := 0.05 + float64(rng.Float()*0.15)
		decay := rng.Float() * 0.001
		m := &model{make([]float64, featureCount)}
		order := make([]int, trainingRows)
		for row := range order {
			order[row] = row
		}
		hash := lib.NewHash()
		step := 0
		for range epochs {
			shuffle(order, rng)
			for _, row := range order {
				m.learn(rows, row, startRate/(1+float64(step)/trainingRows), decay)
				step++
			}
			logLoss, right := evaluate(m, rows)
			hash.AddFloat(logLoss)
			hash.AddInt(right)
		}
		for _, b := range calibrate(m, rows) {
			hash.AddInt(b.rows)
			hash.AddInt(b.accepted)
			hash.AddFloat(b.predicted)
		}
		for _, weight := range m.weights {
			hash.AddFloat(weight)
		}
		return hash.Value()
	})
}
