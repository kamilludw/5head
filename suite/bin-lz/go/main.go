package main

import (
	"bytes"
	"fmt"
	"log"

	lib "fivehead/lib/go"
)

const (
	logSize   = 5_242_880
	textSize  = 4_194_304
	blockSize = 262_144

	tableBits = 14
	minMatch  = 4
	maxOffset = 65_535
	// The format wants the end of a block free of matches.
	lastMatchStart = 12
	lastLiterals   = 5
)

// --- Compressing

func appendLength(out []byte, length int) []byte {
	for ; length >= 255; length -= 255 {
		out = append(out, 255)
	}
	return append(out, byte(length))
}

func appendLiterals(out, literals []byte, matchNibble int) []byte {
	count := len(literals)
	out = append(out, byte(min(count, 15)<<4|matchNibble))
	if count >= 15 {
		out = appendLength(out, count-15)
	}
	return append(out, literals...)
}

func appendSequence(out, literals []byte, offset, matchLength int) []byte {
	extra := matchLength - minMatch
	out = appendLiterals(out, literals, min(extra, 15))
	out = append(out, byte(offset), byte(offset>>8))
	if extra >= 15 {
		out = appendLength(out, extra-15)
	}
	return out
}

func readWord(input []byte, at int) uint32 {
	b := input[at : at+4]
	return uint32(b[0]) | uint32(b[1])<<8 | uint32(b[2])<<16 | uint32(b[3])<<24
}

func compress(input []byte) []byte {
	table := make([]int32, 1<<tableBits)
	for slot := range table {
		table[slot] = -1
	}
	out := make([]byte, 0, len(input)+len(input)/255+16)
	literals, pos := 0, 0
	for pos+lastMatchStart <= len(input) {
		word := readWord(input, pos)
		slot := word * 2654435761 >> (32 - tableBits)
		candidate := int(table[slot])
		table[slot] = int32(pos)
		if candidate < 0 || pos-candidate > maxOffset || readWord(input, candidate) != word {
			pos++
			continue
		}
		end := pos + minMatch
		offset := pos - candidate
		for end+lastLiterals < len(input) && input[end] == input[end-offset] {
			end++
		}
		out = appendSequence(out, input[literals:pos], offset, end-pos)
		pos = end
		literals = end
	}
	return appendLiterals(out, input[literals:], 0)
}

// --- Decompressing

type reader struct {
	bytes []byte
	pos   int
}

func (r *reader) byte() byte {
	b := r.bytes[r.pos]
	r.pos++
	return b
}

// length reads a length that starts with four bits of the token.
func (r *reader) length(nibble byte) int {
	length := int(nibble)
	if nibble < 15 {
		return length
	}
	for {
		b := r.byte()
		length += int(b)
		if b < 255 {
			return length
		}
	}
}

func decompress(packed []byte, originalSize int) []byte {
	r := reader{bytes: packed}
	out := make([]byte, 0, originalSize)
	for {
		token := r.byte()
		literals := r.length(token >> 4)
		out = append(out, packed[r.pos:r.pos+literals]...)
		r.pos += literals
		if r.pos == len(packed) {
			return out
		}
		low := int(r.byte())
		offset := low | int(r.byte())<<8
		for range minMatch + r.length(token&15) {
			out = append(out, out[len(out)-offset])
		}
	}
}

// --- The log

func makeTime(ms int) string {
	seconds := ms / 1000
	minutes := seconds / 60
	hours := minutes / 60
	return fmt.Sprintf("2026-10-%02dT%02d:%02d:%02d.%03dZ", 5+hours/24, hours%24, minutes%60, seconds%60, ms%1000)
}

func makeEvent(rng *lib.Rng) string {
	kind := rng.Below(10)
	screen := fmt.Sprintf("SCR-%06d", 1+rng.Below(3000))
	switch {
	case kind < 6:
		campaign := 1 + rng.Below(80)
		shown := 7800 + rng.Below(8)*1000 + rng.Below(400)
		return fmt.Sprintf("INFO player %s played cmp-%03d for %d ms, loaded in %d ms", screen, campaign, shown, 20+rng.Below(300))
	case kind == 6:
		return fmt.Sprintf("WARN player %s skipped cmp-%03d: creative is not in the cache", screen, 1+rng.Below(80))
	case kind == 7:
		return fmt.Sprintf("ERROR network %s lost its connection for %d ms, retry %d", screen, rng.Below(90_000), 1+rng.Below(5))
	default:
		return fmt.Sprintf("INFO sync %s fetched %d files, %d bytes, etag %08x", screen, 1+rng.Below(40), rng.Next(), rng.Next())
	}
}

func makeLog() []byte {
	rng := lib.NewRng(1)
	var text bytes.Buffer
	time := 0
	for text.Len() < logSize {
		time += rng.Below(400)
		fmt.Fprintf(&text, "%s %s\n", makeTime(time), makeEvent(rng))
	}
	return text.Bytes()[:logSize]
}

func main() {
	text := makeLog()

	lib.Run(func(i int) uint32 {
		start := lib.NewRng(uint32(i)).Below(logSize - textSize + 1)
		hash := lib.NewHash()
		for from := start; from < start+textSize; from += blockSize {
			block := text[from : from+blockSize]
			packed := compress(block)
			if !bytes.Equal(decompress(packed, len(block)), block) {
				log.Fatalf("the block at %d did not survive", from)
			}
			if i%8 == 7 {
				hash.AddBytes(packed)
			} else {
				hash.AddInt(len(packed))
			}
		}
		return hash.Value()
	})
}
