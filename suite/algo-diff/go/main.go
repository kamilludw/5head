package main

import (
	"fmt"
	"log"
	"slices"
	"strings"

	lib "fivehead/lib/go"
)

const (
	documentCount = 8
	lineCount     = 3000
	contextLines  = 3
)

var words = []string{
	"screen", "loop", "slot", "region", "street", "floor", "price", "window", "hour", "day", "list", "map",
	"when", "then", "else", "return", "set", "get", "from", "to", "count", "limit", "first", "last",
}

// change replaces the old lines from oldStart up to oldEnd by the new lines from newStart up to newEnd.
type change struct{ oldStart, oldEnd, newStart, newEnd int }

// lineKind is also the prefix of the line in a patch.
type lineKind byte

const (
	keep lineKind = ' '
	drop lineKind = '-'
	add  lineKind = '+'
)

type hunkLine struct {
	kind lineKind
	text string
}

type hunk struct {
	oldStart, oldCount, newStart, newCount int
	lines                                  []hunkLine
}

func drawLine(rng *lib.Rng) string {
	indent := strings.Repeat("  ", rng.Below(4))
	switch rng.Below(10) {
	case 0:
		return ""
	case 1:
		return indent + "}"
	}
	drawn := make([]string, 2+rng.Below(6))
	for n := range drawn {
		drawn[n] = words[rng.Below(len(words))]
	}
	return indent + strings.Join(drawn, " ")
}

func makeDocument(seed uint32) string {
	rng := lib.NewRng(seed)
	lines := make([]string, lineCount)
	for n := range lines {
		lines[n] = drawLine(rng)
	}
	return strings.Join(lines, "\n")
}

func revise(rng *lib.Rng, text string) string {
	lines := strings.Split(text, "\n")
	var revised []string
	for at := 0; at < len(lines); at++ {
		fate := rng.Below(100)
		if fate < 3 {
			continue
		}
		if fate == 9 {
			at += rng.Below(20)
			continue
		}
		fresh := 0
		if fate < 9 {
			fresh = 1
		} else if fate == 10 {
			fresh = 1 + rng.Below(20)
		}
		for range fresh {
			revised = append(revised, drawLine(rng))
		}
		if fate >= 6 {
			revised = append(revised, lines[at])
		}
	}
	return strings.Join(revised, "\n")
}

// numberLines gives equal lines equal numbers.
func numberLines(lines []string, numbers map[string]int32) []int32 {
	numbered := make([]int32, len(lines))
	for n, line := range lines {
		number, ok := numbers[line]
		if !ok {
			number = int32(len(numbers))
			numbers[line] = number
		}
		numbered[n] = number
	}
	return numbered
}

// comesByAdding tells whether the best way to diagonal k in round d adds a line, coming from k+1;
// centre is where diagonal 0 is.
func comesByAdding(reach []int32, centre, k, d int) bool {
	return k == -d || k != d && reach[centre+k-1] < reach[centre+k+1]
}

// findRounds is Myers' greedy algorithm. It returns, for each round but the last,
// how far each diagonal from -d to d got in the old version.
func findRounds(old, fresh []int32) [][]int32 {
	var rounds [][]int32
	centre := len(old) + len(fresh) + 1
	reach := make([]int32, 2*centre+1)
	for d := 0; ; d++ {
		for k := -d; k <= d; k += 2 {
			var x int
			if comesByAdding(reach, centre, k, d) {
				x = int(reach[centre+k+1])
			} else {
				x = int(reach[centre+k-1]) + 1
			}
			y := x - k
			for x < len(old) && y < len(fresh) && old[x] == fresh[y] {
				x++
				y++
			}
			reach[centre+k] = int32(x)
			if x >= len(old) && y >= len(fresh) {
				return rounds
			}
		}
		rounds = append(rounds, slices.Clone(reach[centre-d:centre+d+1]))
	}
}

// findChanges follows the rounds back from the end of both versions.
func findChanges(rounds [][]int32, oldLength, newLength int) []change {
	var changes []change
	x, y := oldLength, newLength
	for d := len(rounds); d > 0; d-- {
		reach := rounds[d-1]
		k := x - y
		c := change{}
		if comesByAdding(reach, d-1, k, d) {
			c.oldStart = int(reach[d-1+k+1])
			c.newStart = c.oldStart - (k + 1)
			c.oldEnd, c.newEnd = c.oldStart, c.newStart+1
		} else {
			c.oldStart = int(reach[d-1+k-1])
			c.newStart = c.oldStart - (k - 1)
			c.oldEnd, c.newEnd = c.oldStart+1, c.newStart
		}
		x, y = c.oldStart, c.newStart
		if last := len(changes) - 1; last >= 0 && changes[last].oldStart == c.oldEnd && changes[last].newStart == c.newEnd {
			changes[last].oldStart = c.oldStart
			changes[last].newStart = c.newStart
			continue
		}
		changes = append(changes, c)
	}
	slices.Reverse(changes)
	return changes
}

func makeHunk(changes []change, old, fresh []string) hunk {
	first := changes[0]
	before := min(first.oldStart, contextLines)
	h := hunk{oldStart: first.oldStart - before, newStart: first.newStart - before}
	push := func(kind lineKind, lines []string) {
		for _, text := range lines {
			h.lines = append(h.lines, hunkLine{kind, text})
		}
	}
	at := h.oldStart
	added, dropped := 0, 0
	for _, c := range changes {
		push(keep, old[at:c.oldStart])
		push(drop, old[c.oldStart:c.oldEnd])
		push(add, fresh[c.newStart:c.newEnd])
		dropped += c.oldEnd - c.oldStart
		added += c.newEnd - c.newStart
		at = c.oldEnd
	}
	push(keep, old[at:min(at+contextLines, len(old))])
	h.oldCount = len(h.lines) - added
	h.newCount = len(h.lines) - dropped
	return h
}

func makeHunks(changes []change, old, fresh []string) []hunk {
	var hunks []hunk
	start := 0
	for n := 1; n <= len(changes); n++ {
		if n < len(changes) && changes[n].oldStart-changes[n-1].oldEnd <= 2*contextLines {
			continue
		}
		hunks = append(hunks, makeHunk(changes[start:n], old, fresh))
		start = n
	}
	return hunks
}

func formatPatch(hunks []hunk) string {
	var text strings.Builder
	for _, h := range hunks {
		fmt.Fprintf(&text, "@@ -%d,%d +%d,%d @@\n", h.oldStart+1, h.oldCount, h.newStart+1, h.newCount)
		for _, line := range h.lines {
			text.WriteByte(byte(line.kind))
			text.WriteString(line.text)
			text.WriteByte('\n')
		}
	}
	return text.String()
}

func applyPatch(old []string, hunks []hunk) ([]string, error) {
	var result []string
	at := 0
	for _, h := range hunks {
		result = append(result, old[at:h.oldStart]...)
		at = h.oldStart
		for _, line := range h.lines {
			if line.kind != add {
				if at == len(old) || old[at] != line.text {
					return nil, fmt.Errorf("the patch does not fit at line %d", at+1)
				}
				at++
			}
			if line.kind != drop {
				result = append(result, line.text)
			}
		}
	}
	return append(result, old[at:]...), nil
}

func main() {
	documents := make([]string, documentCount)
	for n := range documents {
		documents[n] = makeDocument(uint32(n + 1))
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for _, text := range documents {
			revised := revise(rng, text)
			old := strings.Split(text, "\n")
			fresh := strings.Split(revised, "\n")

			numbers := make(map[string]int32)
			rounds := findRounds(numberLines(old, numbers), numberLines(fresh, numbers))
			hunks := makeHunks(findChanges(rounds, len(old), len(fresh)), old, fresh)
			patch := formatPatch(hunks)
			patched, err := applyPatch(old, hunks)
			if err != nil {
				log.Fatal(err)
			}
			if strings.Join(patched, "\n") != revised {
				log.Fatal("the patch does not lead to the new version")
			}

			hash.AddInt(len(rounds))
			for _, h := range hunks {
				hash.AddInt(h.oldStart)
				hash.AddInt(h.oldCount)
				hash.AddInt(h.newStart)
				hash.AddInt(h.newCount)
			}
			hash.AddInt(len(patch))
			if i%8 == 7 {
				hash.AddBytes([]byte(patch))
			}
		}
		return hash.Value()
	})
}
