package main

import (
	"cmp"
	"math"
	"slices"
	"strconv"

	lib "fivehead/lib/go"
)

const (
	nameCount      = 100_000
	namesToday     = 2000
	suggestions    = 1000
	lookups        = 4000
	maxSuggestions = 10
)

var syllables = []string{
	"an", "bel", "cor", "dra", "el", "fim", "gor", "hal", "in", "jas", "kel", "lor",
	"mi", "nor", "ost", "pra", "quil", "ros", "sta", "tor", "um", "vel", "wes", "zan",
}

type name struct {
	id     int
	text   string
	weight int
}

func drawNames(rng *lib.Rng, count, firstID int) []name {
	names := make([]name, count)
	for n := range names {
		names[n] = drawName(rng, firstID+n)
	}
	return names
}

func drawName(rng *lib.Rng, id int) name {
	text := ""
	for range 3 + rng.Below(2) {
		text += syllables[rng.Below(len(syllables))]
	}
	if rng.Below(4) != 0 {
		text += " " + strconv.Itoa(1+rng.Below(99))
	}
	u := rng.Float()
	return name{id, text, int(math.Floor(u * u * u * 1_000_000))}
}

// byRank puts the best first.
func byRank(a, b *name) int {
	return cmp.Or(cmp.Compare(b.weight, a.weight), cmp.Compare(a.id, b.id))
}

// betterOf takes a nil for a.
func betterOf(a, b *name) *name {
	if a != nil && byRank(a, b) < 0 {
		return a
	}
	return b
}

type node struct {
	children map[byte]*node
	name     *name // that ends here
	best     *name // here or below
}

func newNode(best *name) *node { return &node{children: make(map[byte]*node), best: best} }

// walk follows the letters; nil if that leads nowhere.
func (n *node) walk(letters string) *node {
	for at := 0; at < len(letters) && n != nil; at++ {
		n = n.children[letters[at]]
	}
	return n
}

// candidate is a name, or a node that stands for all names below it.
type candidate struct {
	best *name
	node *node
}

// candidateHeap is a binary heap with the best candidate on top.
type candidateHeap struct{ items []candidate }

func (h *candidateHeap) push(item candidate) {
	i := len(h.items)
	h.items = append(h.items, item)
	for i > 0 {
		parent := (i - 1) / 2
		if byRank(item.best, h.items[parent].best) > 0 {
			break
		}
		h.items[i] = h.items[parent]
		i = parent
	}
	h.items[i] = item
}

func (h *candidateHeap) pop() (top candidate, ok bool) {
	if len(h.items) == 0 {
		return candidate{}, false
	}
	top = h.items[0]
	last := h.items[len(h.items)-1]
	h.items = h.items[:len(h.items)-1]
	if len(h.items) > 0 {
		h.siftDown(last)
	}
	return top, true
}

// siftDown puts item in the place of the top and lets it sink.
func (h *candidateHeap) siftDown(item candidate) {
	items := h.items
	i := 0
	for {
		child := 2*i + 1
		if child >= len(items) {
			break
		}
		if child+1 < len(items) && byRank(items[child+1].best, items[child].best) < 0 {
			child++
		}
		if byRank(item.best, items[child].best) < 0 {
			break
		}
		items[i] = items[child]
		i = child
	}
	items[i] = item
}

type trie struct{ root *node }

// newTrie takes at least one name.
func newTrie(names []name) *trie {
	t := &trie{newNode(&names[0])}
	for n := range names {
		t.insert(&names[n])
	}
	return t
}

func (t *trie) insert(added *name) {
	n := t.root
	n.best = betterOf(n.best, added)
	for at := range len(added.text) {
		child := n.children[added.text[at]]
		if child == nil {
			child = newNode(added)
			n.children[added.text[at]] = child
		} else {
			child.best = betterOf(child.best, added)
		}
		n = child
	}
	n.name = betterOf(n.name, added)
}

// suggest returns the best names that start with prefix.
func (t *trie) suggest(prefix string) []*name {
	start := t.root.walk(prefix)
	if start == nil {
		return nil
	}
	var names []*name
	var heap candidateHeap
	heap.push(candidate{start.best, start})
	for top, ok := heap.pop(); ok; top, ok = heap.pop() {
		if top.node == nil {
			names = append(names, top.best)
			if len(names) == maxSuggestions {
				break
			}
			continue
		}
		if top.node.name != nil {
			heap.push(candidate{top.node.name, nil})
		}
		for _, child := range top.node.children {
			heap.push(candidate{child.best, child})
		}
	}
	return names
}

// lookup returns the names within one edit of query, in no particular order.
func (t *trie) lookup(query string) []*name {
	var names []*name
	add := func(n *node) {
		if n != nil && n.name != nil && !slices.Contains(names, n.name) {
			names = append(names, n.name)
		}
	}
	n := t.root
	for at := 0; at < len(query) && n != nil; at++ {
		add(n.walk(query[at+1:]))
		for letter, child := range n.children {
			add(child.walk(query[at:]))
			if letter != query[at] {
				add(child.walk(query[at+1:]))
			}
		}
		n = n.children[query[at]]
	}
	if n != nil {
		add(n)
		for _, child := range n.children {
			add(child)
		}
	}
	return names
}

func misspell(rng *lib.Rng, text string) string {
	at := rng.Below(len(text))
	kind := rng.Below(3)
	letter := ""
	if kind != 0 {
		letter = string(rune('a' + rng.Below(26)))
	}
	if kind == 2 {
		return text[:at] + letter + text[at:]
	}
	return text[:at] + letter + text[at+1:]
}

func hashNames(hash *lib.Hash, names []*name) {
	hash.AddInt(len(names))
	for _, n := range names {
		hash.AddInt(n.id)
	}
}

func main() {
	names := drawNames(lib.NewRng(1), nameCount, 0)
	index := newTrie(names)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 2))
		hash := lib.NewHash()
		today := drawNames(rng, namesToday, nameCount)
		todayIndex := newTrie(today)
		drawText := func() string {
			if rng.Below(8) == 0 {
				return today[rng.Below(namesToday)].text
			}
			return names[rng.Below(nameCount)].text
		}

		for range suggestions {
			text := drawText()
			prefix := text[:min(1+rng.Below(6), len(text))]
			found := append(index.suggest(prefix), todayIndex.suggest(prefix)...)
			slices.SortFunc(found, byRank)
			hashNames(hash, found[:min(maxSuggestions, len(found))])
		}
		for range lookups {
			query := misspell(rng, drawText())
			if rng.Below(4) == 0 {
				query = misspell(rng, query)
			}
			found := append(index.lookup(query), todayIndex.lookup(query)...)
			slices.SortFunc(found, byRank)
			hashNames(hash, found)
		}
		return hash.Value()
	})
}
