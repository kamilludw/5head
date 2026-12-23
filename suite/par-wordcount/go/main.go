package main

import (
	"cmp"
	"fmt"
	"slices"
	"strings"
	"sync"

	lib "fivehead/lib/go"
)

const (
	textBytes      = 20_000_000
	threads        = 4
	partBytes      = 4_000_000
	vocabularySize = 100_000
	topCount       = 1000
)

var syllables = []string{
	"ba", "con", "de", "el", "fi", "gra", "ho", "in", "ju", "ker", "lo", "men",
	"na", "or", "pla", "que", "ri", "sta", "tion", "un", "ver", "wi", "yo", "zen",
}

type wordCount struct {
	word  string
	count int
}

func makeText(rng *lib.Rng) []byte {
	vocabulary := make([]string, vocabularySize)
	for i := range vocabulary {
		for range 1 + rng.Below(4) {
			vocabulary[i] += syllables[rng.Below(len(syllables))]
		}
	}
	var text []byte
	startsSentence := true
	for len(text) < textBytes {
		u := rng.Float()
		at := len(text)
		text = append(text, vocabulary[int(u*u*u*vocabularySize)]...)
		if startsSentence || rng.Below(20) == 0 {
			text[at] -= 'a' - 'A'
		}
		next := rng.Below(16)
		startsSentence = next == 1
		switch next {
		case 0:
			text = append(text, ", "...)
		case 1:
			text = append(text, ". "...)
		case 2:
			text = append(text, '-')
		case 3:
			text = append(text, '\n')
		case 4:
			text = fmt.Appendf(text, " %d ", rng.Below(1000))
		default:
			text = append(text, ' ')
		}
	}
	return text
}

func isLetter(b byte) bool {
	lower := b | 0x20
	return lower >= 'a' && lower <= 'z'
}

// findCut returns the first place from at on that is not inside a word.
func findCut(text []byte, at int) int {
	for at < len(text) && isLetter(text[at]) {
		at++
	}
	return at
}

func countWords(part []byte) map[string]int {
	counts := map[string]int{}
	text := strings.ToLower(string(part))
	for word := range strings.FieldsFuncSeq(text, func(r rune) bool { return r < 'a' || r > 'z' }) {
		counts[word]++
	}
	return counts
}

func main() {
	text := makeText(lib.NewRng(1))

	lib.Run(func(i int) uint32 {
		start := lib.NewRng(uint32(i)).Below(textBytes - threads*partBytes + 1)
		parts := make([]map[string]int, threads)
		var wg sync.WaitGroup
		for t := range parts {
			from := findCut(text, start+t*partBytes)
			to := findCut(text, start+(t+1)*partBytes)
			wg.Go(func() { parts[t] = countWords(text[from:to]) })
		}
		wg.Wait()

		totals := map[string]int{}
		words := 0
		for _, counts := range parts {
			for word, count := range counts {
				totals[word] += count
				words += count
			}
		}
		ranked := make([]wordCount, 0, len(totals))
		for word, count := range totals {
			ranked = append(ranked, wordCount{word, count})
		}
		slices.SortFunc(ranked, func(a, b wordCount) int {
			return cmp.Or(cmp.Compare(b.count, a.count), strings.Compare(a.word, b.word))
		})

		hash := lib.NewHash()
		hash.AddInt(words)
		hash.AddInt(len(totals))
		for _, entry := range ranked[:topCount] {
			hash.AddString(entry.word)
			hash.AddInt(entry.count)
		}
		return hash.Value()
	})
}
