package main

import (
	"bytes"
	"fmt"
	"log"
	"math/bits"
	"slices"

	lib "fivehead/lib/go"
)

const (
	sourceSize  = 524_288
	blocks      = 48
	minBlock    = 32_768
	blockSpread = 65_537

	symbols    = 256
	maxBits    = 12
	headerSize = symbols / 2
)

// --- The tree

// node is a leaf if it has no children.
type node struct {
	weight, order int
	symbol        byte
	left, right   *node
}

func (n *node) isBefore(other *node) bool {
	return n.weight < other.weight || n.weight == other.weight && n.order < other.order
}

type heap struct{ nodes []*node }

func (h *heap) push(n *node) {
	h.nodes = append(h.nodes, n)
	at := len(h.nodes) - 1
	for at > 0 {
		parent := (at - 1) / 2
		if !h.nodes[at].isBefore(h.nodes[parent]) {
			return
		}
		h.swap(at, parent)
		at = parent
	}
}

// pop needs a heap that is not empty.
func (h *heap) pop() *node {
	last := len(h.nodes) - 1
	h.swap(0, last)
	least := h.nodes[last]
	h.nodes = h.nodes[:last]
	at := 0
	for {
		child := 2*at + 1
		if child >= last {
			return least
		}
		if child+1 < last && h.nodes[child+1].isBefore(h.nodes[child]) {
			child++
		}
		if !h.nodes[child].isBefore(h.nodes[at]) {
			return least
		}
		h.swap(at, child)
		at = child
	}
}

func (h *heap) swap(a, b int) { h.nodes[a], h.nodes[b] = h.nodes[b], h.nodes[a] }

func buildTree(counts *[symbols]int) *node {
	var h heap
	for symbol, weight := range counts {
		if weight > 0 {
			h.push(&node{weight: weight, order: symbol, symbol: byte(symbol)})
		}
	}
	for order := symbols; len(h.nodes) > 1; order++ {
		left := h.pop()
		right := h.pop()
		h.push(&node{weight: left.weight + right.weight, order: order, left: left, right: right})
	}
	return h.pop()
}

func (n *node) setDepths(depth int, depths *[symbols]uint8) {
	if n.left == nil {
		depths[n.symbol] = uint8(max(depth, 1))
		return
	}
	n.left.setDepths(depth+1, depths)
	n.right.setDepths(depth+1, depths)
}

func findLengths(counts [symbols]int) [symbols]uint8 {
	for {
		var lengths [symbols]uint8
		buildTree(&counts).setDepths(0, &lengths)
		if slices.Max(lengths[:]) <= maxBits {
			return lengths
		}
		for symbol, count := range counts {
			counts[symbol] = (count + 1) / 2
		}
	}
}

func canonicalCodes(lengths *[symbols]uint8) [symbols]uint16 {
	var codes [symbols]uint16
	code := uint16(0)
	for length := uint8(1); length <= maxBits; length++ {
		code <<= 1
		for symbol := range symbols {
			if lengths[symbol] == length {
				codes[symbol] = code
				code++
			}
		}
	}
	return codes
}

// --- The bits

func encode(input []byte) []byte {
	var counts [symbols]int
	for _, symbol := range input {
		counts[symbol]++
	}
	lengths := findLengths(counts)
	codes := canonicalCodes(&lengths)

	totalBits := 0
	for symbol, count := range counts {
		totalBits += count * int(lengths[symbol])
	}
	output := make([]byte, headerSize+(totalBits+7)/8)
	for n := range headerSize {
		output[n] = lengths[2*n]<<4 | lengths[2*n+1]
	}

	size := headerSize
	buffer := uint32(0)
	pending := uint8(0)
	for _, symbol := range input {
		length := lengths[symbol]
		buffer = buffer<<length | uint32(codes[symbol])
		pending += length
		for pending >= 8 {
			pending -= 8
			output[size] = byte(buffer >> pending)
			size++
		}
	}
	if pending > 0 {
		output[size] = byte(buffer << (8 - pending))
	}
	return output
}

// makeTable gives, for every 12 bits, the symbol they start with, and in the low four bits the length of its code.
func makeTable(lengths *[symbols]uint8) []uint16 {
	table := make([]uint16, 1<<maxBits)
	for symbol, code := range canonicalCodes(lengths) {
		length := lengths[symbol]
		if length == 0 {
			continue
		}
		free := maxBits - length
		entries := table[int(code)<<free : (int(code)+1)<<free]
		for n := range entries {
			entries[n] = uint16(symbol)<<4 | uint16(length)
		}
	}
	return table
}

func decode(packed []byte, originalSize int) []byte {
	var lengths [symbols]uint8
	for n, pair := range packed[:headerSize] {
		lengths[2*n] = pair >> 4
		lengths[2*n+1] = pair & 15
	}
	table := makeTable(&lengths)

	output := make([]byte, originalSize)
	pos := headerSize
	buffer := uint32(0)
	pending := 0
	for n := range output {
		for pending < maxBits {
			next := byte(0)
			if pos < len(packed) {
				next = packed[pos]
			}
			pos++
			buffer = buffer<<8 | uint32(next)
			pending += 8
		}
		entry := table[buffer>>(pending-maxBits)&(1<<maxBits-1)]
		output[n] = byte(entry >> 4)
		pending -= int(entry & 15)
	}
	return output
}

// --- The sources

func makeText(rng *lib.Rng) []byte {
	var text bytes.Buffer
	for text.Len() < sourceSize {
		fmt.Fprintf(&text, "%02d:%02d ", rng.Below(24), rng.Below(60))
		fmt.Fprintf(&text, "SCR-%06d played cmp-%03d for %d ms\n", rng.Below(3000), rng.Below(80), 7800+rng.Below(9000))
	}
	return text.Bytes()[:sourceSize]
}

// makeResiduals makes each group of 16 values half as common as the one before.
func makeResiduals(rng *lib.Rng) []byte {
	residuals := make([]byte, sourceSize)
	for n := range residuals {
		group := min(bits.LeadingZeros32(rng.Next()), 15)
		residuals[n] = byte(16*group + rng.Below(16))
	}
	return residuals
}

func makeHex(rng *lib.Rng) []byte {
	digits := make([]byte, sourceSize)
	for n := range digits {
		digits[n] = "0123456789abcdef"[rng.Below(16)]
	}
	return digits
}

func makeMask(rng *lib.Rng) []byte {
	mask := make([]byte, 0, sourceSize)
	for len(mask) < sourceSize {
		length := 1 + rng.Below(50_000)
		value := byte(255 * rng.Below(2))
		mask = append(mask, bytes.Repeat([]byte{value}, length)...)
	}
	return mask[:sourceSize]
}

func main() {
	setup := lib.NewRng(1)
	sources := [][]byte{makeText(setup), makeResiduals(setup), makeHex(setup), makeMask(setup)}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for n := range blocks {
			source := sources[rng.Below(len(sources))]
			size := minBlock + rng.Below(blockSpread)
			from := rng.Below(sourceSize - size)
			block := source[from : from+size]
			packed := encode(block)
			if !bytes.Equal(decode(packed, size), block) {
				log.Fatalf("block %d did not survive", n)
			}
			hash.AddBytes(packed[:headerSize])
			if i%8 == 7 {
				hash.AddBytes(packed)
			} else {
				hash.AddInt(len(packed))
			}
		}
		return hash.Value()
	})
}
