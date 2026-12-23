package main

import (
	"cmp"
	"container/heap"
	"slices"
	"strings"

	lib "fivehead/lib/go"
)

const (
	wordCount = 20_000
	textCount = 30_000
	liveCount = 20_000
	k1        = 1.2
	b         = 0.75
)

var (
	syllables  = []string{"ba", "cor", "den", "el", "fi", "gra", "hu", "in", "jo", "kel", "li", "mon", "ne", "or", "pa", "qui", "ra", "sto", "ti", "ul", "ver", "wa", "xe", "zo"}
	separators = []string{" ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", ", ", ". ", "-"}
)

type posting struct{ doc, count int }

type result struct {
	doc   int
	score float64
}

func tokenise(text string) []string {
	return strings.FieldsFunc(strings.ToLower(text), func(r rune) bool {
		return (r < 'a' || r > 'z') && (r < '0' || r > '9')
	})
}

func compareResults(a, b result) int {
	return cmp.Or(cmp.Compare(b.score, a.score), cmp.Compare(a.doc, b.doc))
}

// resultHeap has the worst result on top.
type resultHeap []result

func (h resultHeap) Len() int           { return len(h) }
func (h resultHeap) Less(i, j int) bool { return compareResults(h[i], h[j]) > 0 }
func (h resultHeap) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *resultHeap) Push(x any)        { *h = append(*h, x.(result)) }
func (h *resultHeap) Pop() any {
	last := (*h)[len(*h)-1]
	*h = (*h)[:len(*h)-1]
	return last
}

// offer keeps the best limit results.
func (h *resultHeap) offer(r result, limit int) {
	if len(*h) < limit {
		heap.Push(h, r)
	} else if compareResults(r, (*h)[0]) < 0 {
		(*h)[0] = r
		heap.Fix(h, 0)
	}
}

type index struct {
	totalLength int
	postings    map[string][]posting
	lengths     map[int]int
}

func newIndex() *index {
	return &index{postings: map[string][]posting{}, lengths: map[int]int{}}
}

// add needs a doc higher than any before it.
func (x *index) add(doc int, text string) {
	tokens := tokenise(text)
	counts := map[string]int{}
	for _, token := range tokens {
		counts[token]++
	}
	for term, count := range counts {
		x.postings[term] = append(x.postings[term], posting{doc, count})
	}
	x.lengths[doc] = len(tokens)
	x.totalLength += len(tokens)
}

// remove needs the text that the document was added with.
func (x *index) remove(doc int, text string) {
	tokens := tokenise(text)
	for term := range distinct(tokens) {
		list := x.postings[term]
		at, _ := slices.BinarySearchFunc(list, doc, func(p posting, doc int) int { return cmp.Compare(p.doc, doc) })
		list = slices.Delete(list, at, at+1)
		if len(list) == 0 {
			delete(x.postings, term)
		} else {
			x.postings[term] = list
		}
	}
	delete(x.lengths, doc)
	x.totalLength -= len(tokens)
}

func distinct(tokens []string) map[string]struct{} {
	set := map[string]struct{}{}
	for _, token := range tokens {
		set[token] = struct{}{}
	}
	return set
}

func (x *index) search(query string, limit int) []result {
	docCount := float64(len(x.lengths))
	average := float64(x.totalLength) / docCount
	scores := map[int]float64{}
	var seen []string
	for _, term := range tokenise(query) {
		list, ok := x.postings[term]
		if !ok || slices.Contains(seen, term) {
			continue
		}
		seen = append(seen, term)
		df := float64(len(list))
		idf := lib.Ln(1 + (docCount-df+0.5)/(df+0.5))
		for _, p := range list {
			count := float64(p.count)
			norm := float64(k1 * (1 - b + b*float64(x.lengths[p.doc])/average))
			scores[p.doc] += idf * float64(count*(k1+1)) / (count + norm)
		}
	}
	top := make(resultHeap, 0, limit)
	for doc, score := range scores {
		top.offer(result{doc, score}, limit)
	}
	slices.SortFunc(top, compareResults)
	return top
}

func makeWords(rng *lib.Rng) []string {
	words := make([]string, wordCount)
	for i := range words {
		var word strings.Builder
		for range 2 + rng.Below(3) {
			word.WriteString(syllables[rng.Below(24)])
		}
		words[i] = word.String()
	}
	return words
}

func makeText(rng *lib.Rng, words []string, count int) string {
	var text strings.Builder
	for n := range count {
		u := rng.Float()
		word := words[int(u*u*u*wordCount)]
		if rng.Below(8) == 0 {
			word = strings.ToUpper(word[:1]) + word[1:]
		}
		text.WriteString(word)
		if n < count-1 {
			text.WriteString(separators[rng.Below(16)])
		}
	}
	return text.String()
}

func main() {
	words := makeWords(lib.NewRng(1))
	textRng := lib.NewRng(2)
	texts := make([]string, textCount)
	for i := range texts {
		texts[i] = makeText(textRng, words, 20+textRng.Below(80))
	}
	x := newIndex()
	live := make([]int, liveCount)
	for doc := range live {
		live[doc] = doc
		x.add(doc, texts[doc])
	}
	nextDoc := liveCount

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 10))
		hash := lib.NewHash()
		for range 100 {
			slot := rng.Below(liveCount)
			old := live[slot]
			x.remove(old, texts[old%textCount])
			x.add(nextDoc, texts[nextDoc%textCount])
			live[slot] = nextDoc
			nextDoc++
		}
		for range 60 {
			results := x.search(makeText(rng, words, 3), 10)
			hash.AddInt(len(results))
			for _, r := range results {
				hash.AddInt(r.doc)
				hash.AddFloat(r.score)
			}
		}
		hash.AddInt(len(x.postings))
		hash.AddInt(x.totalLength)
		return hash.Value()
	})
}
