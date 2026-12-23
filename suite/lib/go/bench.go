// Package lib is what every suite project shares; see suite/CONTRACT.md.
package lib

import (
	"encoding/json/v2"
	"fmt"
	"log"
	"math"
	"os"
	"strconv"
	"time"
)

// Run times iteration for as many rounds as the first argument says and prints the result as one JSON line.
func Run(iteration func(i int) uint32) {
	rounds := 10
	if len(os.Args) > 1 {
		n, err := strconv.Atoi(os.Args[1])
		if err != nil {
			log.Fatal(err)
		}
		rounds = n
	}
	iterationsMs := make([]float64, 0, rounds)
	checksum := NewHash()
	for i := range rounds {
		start := time.Now()
		result := iteration(i)
		iterationsMs = append(iterationsMs, float64(time.Since(start).Nanoseconds())/1e6)
		checksum.Add(result)
	}
	PrintResult(checksum.Value(), iterationsMs)
}

func PrintResult(checksum uint32, iterationsMs []float64) {
	line, err := json.Marshal(struct {
		Checksum     string    `json:"checksum"`
		IterationsMs []float64 `json:"iterationsMs"`
	}{fmt.Sprintf("%08x", checksum), iterationsMs})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(string(line))
}

// Rng is xorshift32.
type Rng struct{ state uint32 }

func NewRng(seed uint32) *Rng {
	// Spread small seeds, and avoid the one state xorshift never leaves.
	return &Rng{max((seed+1)*0x9e3779b1, 1)}
}

func (r *Rng) Next() uint32 {
	s := r.state
	s ^= s << 13
	s ^= s >> 17
	s ^= s << 5
	r.state = s
	return s
}

// Below returns an integer in [0, n).
func (r *Rng) Below(n int) int { return int(r.Next() % uint32(n)) }

// Float returns a double in [0, 1).
func (r *Rng) Float() float64 { return float64(r.Next()) / 4294967296 }

// Hash is FNV-1a over 32-bit words.
type Hash struct{ state uint32 }

func NewHash() *Hash { return &Hash{0x811c9dc5} }

func (h *Hash) Value() uint32 { return h.state }

func (h *Hash) Add(n uint32) { h.state = (h.state ^ n) * 0x01000193 }

// AddInt hashes the low 32 bits.
func (h *Hash) AddInt(n int) { h.Add(uint32(n)) }

// AddFloat hashes the exact bits.
func (h *Hash) AddFloat(x float64) {
	bits := math.Float64bits(x)
	h.Add(uint32(bits >> 32))
	h.Add(uint32(bits))
}

// AddString hashes every code point, then their number.
func (h *Hash) AddString(s string) {
	length := 0
	for _, r := range s {
		h.Add(uint32(r))
		length++
	}
	h.AddInt(length)
}

// AddBytes hashes every byte, then their number.
func (h *Hash) AddBytes(bytes []byte) {
	for _, b := range bytes {
		h.Add(uint32(b))
	}
	h.AddInt(len(bytes))
}
