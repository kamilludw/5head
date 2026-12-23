package main

import (
	"fmt"
	"math"
	"slices"
	"strings"
	"unicode/utf8"

	lib "fivehead/lib/go"
)

const (
	screenCount         = 20_000
	entriesPerIteration = 20_000

	minLat      = 36
	minLon      = -10
	cellDegrees = 0.0025
	columns     = 16_000

	maxMetres       = 100
	metresPerDegree = 111_195
	radian          = 0.017453292519943295
)

type entry struct {
	id       int
	name     string
	lat, lon float64
}

// listing is an entry made ready for comparison.
type listing struct {
	id       int
	name     string
	trigrams []int
	lat, lon float64
	cosLat   float64
}

type links struct {
	clusters          clusters
	compared, matched int
	totalSimilarity   float64
}

// --- Names

// fold turns a lower-case character into a letter, a digit or a space.
func fold(r rune) rune {
	if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
		return r
	}
	switch r {
	case 'á', 'à', 'ä', 'å':
		return 'a'
	case 'é', 'è', 'ë':
		return 'e'
	case 'ó', 'ö', 'ø':
		return 'o'
	case 'ú', 'ü':
		return 'u'
	default:
		return ' '
	}
}

func isNoise(word string) bool {
	return word == "the" || word == "screen" || word == "digital"
}

func spellOut(word string) string {
	switch word {
	case "st", "str":
		return "street"
	case "stn":
		return "station"
	case "mkt":
		return "market"
	case "brg":
		return "bridge"
	case "cstl":
		return "castle"
	default:
		return word
	}
}

func normalise(name string) string {
	var words []string
	for word := range strings.FieldsSeq(strings.Map(fold, strings.ToLower(name))) {
		if !isNoise(word) {
			words = append(words, spellOut(word))
		}
	}
	return strings.Join(words, " ")
}

func digitOf(char byte) int {
	if char == ' ' {
		return 0
	}
	if char >= 'a' {
		return int(char-'a') + 1
	}
	return int(char-'0') + 27
}

// trigramsOf returns them sorted, without repeats.
func trigramsOf(name string) []int {
	padded := " " + name + " "
	var trigrams []int
	for i := 0; i+3 <= len(padded); i++ {
		a, b, c := digitOf(padded[i]), digitOf(padded[i+1]), digitOf(padded[i+2])
		trigrams = append(trigrams, (a*37+b)*37+c)
	}
	slices.Sort(trigrams)
	return slices.Compact(trigrams)
}

// similarity returns shared over all, of two sorted lists.
func similarity(a, b []int) float64 {
	shared := 0
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		x, y := a[i], b[j]
		if x == y {
			shared++
		}
		if x <= y {
			i++
		}
		if y <= x {
			j++
		}
	}
	return float64(shared) / float64(len(a)+len(b)-shared)
}

// --- Linking

// clusters is a union-find: every member's parent. The root of a cluster is its earliest member.
type clusters []int32

func newClusters(size int) clusters {
	parents := make(clusters, size)
	for n := range parents {
		parents[n] = int32(n)
	}
	return parents
}

func (c clusters) rootOf(member int) int {
	n := int32(member)
	for c[n] != n {
		c[n] = c[c[n]]
		n = c[n]
	}
	return int(n)
}

func (c clusters) join(a, b int) {
	rootA, rootB := c.rootOf(a), c.rootOf(b)
	c[max(rootA, rootB)] = int32(min(rootA, rootB))
}

func newListing(e *entry) listing {
	name := normalise(e.name)
	return listing{e.id, name, trigramsOf(name), e.lat, e.lon, lib.Cos(e.lat * radian)}
}

func isNear(a, b *listing) bool {
	dy := float64((a.lat - b.lat) * metresPerDegree)
	dx := float64((a.lon - b.lon) * metresPerDegree * a.cosLat)
	return float64(dx*dx)+float64(dy*dy) <= maxMetres*maxMetres
}

func link(listings []listing, threshold float64) links {
	found := links{clusters: newClusters(len(listings))}
	cells := map[int][]int{}
	for n := range listings {
		l := &listings[n]
		row := int(math.Floor((l.lat - minLat) / cellDegrees))
		column := int(math.Floor((l.lon - minLon) / cellDegrees))
		for r := row - 1; r <= row+1; r++ {
			for c := column - 1; c <= column+1; c++ {
				for _, earlier := range cells[r*columns+c] {
					other := &listings[earlier]
					if !isNear(l, other) {
						continue
					}
					found.compared++
					score := similarity(l.trigrams, other.trigrams)
					if score < threshold {
						continue
					}
					found.matched++
					found.totalSimilarity += score
					found.clusters.join(n, earlier)
				}
			}
		}
		cell := row*columns + column
		cells[cell] = append(cells[cell], n)
	}
	return found
}

func hashClusters(hash *lib.Hash, listings []listing, c clusters) {
	sizes := make([]int, len(listings))
	survivors := make([]*listing, len(listings))
	for n := range listings {
		root := c.rootOf(n)
		sizes[root]++
		if survivors[root] == nil || len(listings[n].name) > len(survivors[root].name) {
			survivors[root] = &listings[n]
		}
	}
	for root := range listings {
		if sizes[root] < 2 {
			continue
		}
		hash.AddInt(listings[root].id)
		hash.AddInt(sizes[root])
		hash.AddInt(survivors[root].id)
		hash.AddString(survivors[root].name)
	}
}

// --- The feed

var (
	shortForms = [][2]string{{"Street", "St."}, {"Street", "Str"}, {"Station", "Stn"}, {"Market", "Mkt"}, {"Bridge", "Brg"}, {"Castle", "Cstl"}}
	accents    = [][2]string{{"a", "å"}, {"o", "ø"}, {"e", "é"}, {"u", "ü"}}
)

func layOut(layout int, name string, s *lib.Screen) string {
	switch layout {
	case 0:
		return fmt.Sprintf("%s %s (%s)", s.Venue, name, s.City)
	case 1:
		return fmt.Sprintf("%s, %s - %s", name, s.City, s.Venue)
	default:
		return fmt.Sprintf("The %s screen, %s, %s", s.Venue, name, s.City)
	}
}

func messyName(rng *lib.Rng, s *lib.Screen) string {
	form := shortForms[rng.Below(len(shortForms))]
	name := layOut(rng.Below(3), strings.Replace(s.Name, form[0], form[1], 1), s)
	if accent := rng.Below(8); accent < len(accents) {
		name = strings.ReplaceAll(name, accents[accent][0], accents[accent][1])
	}
	switch rng.Below(4) {
	case 0:
		name = strings.ToUpper(name)
	case 1:
		name = strings.ToLower(name)
	}
	typo := rng.Below(4)
	at := rng.Below(utf8.RuneCountInString(name) - 1)
	runes := []rune(name)
	switch typo {
	case 0:
		runes[at], runes[at+1] = runes[at+1], runes[at]
	case 1:
		runes = slices.Delete(runes, at, at+1)
	}
	return string(runes)
}

func makeFeed() []entry {
	rng := lib.NewRng(55)
	var feed []entry
	pool := lib.MakePool(screenCount, 4)
	for i := range pool {
		s := &pool[i]
		feed = append(feed, entry{0, fmt.Sprintf("%s, %s %s", s.Name, s.City, s.Venue), s.Lat, s.Lon})
		copies := 0
		if rng.Below(3) == 0 {
			copies = 1 + rng.Below(3)
		}
		for range copies {
			name := messyName(rng, s)
			lat := s.Lat + float64((rng.Float()-0.5)*0.0012)
			lon := s.Lon + float64((rng.Float()-0.5)*0.0012)
			feed = append(feed, entry{0, name, lat, lon})
		}
	}
	for n := len(feed) - 1; n > 0; n-- {
		other := rng.Below(n + 1)
		feed[n], feed[other] = feed[other], feed[n]
	}
	for n := range feed {
		feed[n].id = n + 1
	}
	return feed
}

func main() {
	feed := makeFeed()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		first := rng.Below(len(feed) - entriesPerIteration)
		threshold := 0.55 + float64(rng.Float()*0.25)
		listings := make([]listing, entriesPerIteration)
		for n := range listings {
			listings[n] = newListing(&feed[first+n])
		}
		found := link(listings, threshold)
		hash := lib.NewHash()
		hash.AddInt(found.compared)
		hash.AddInt(found.matched)
		hash.AddFloat(found.totalSimilarity)
		hashClusters(hash, listings, found.clusters)
		return hash.Value()
	})
}
