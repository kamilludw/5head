package main

import (
	"cmp"
	"fmt"
	"slices"
	"strings"

	lib "fivehead/lib/go"
)

const (
	textCount = 5
	lineCount = 8000
	codeWidth = 8
)

var (
	nameWords = []string{
		"HARBOUR", "station", "mARKET", "café", "Straße", "été", "garden", "QUEEN", "north", "bRidge", "Ærø", "MILL",
		"señora", "church", "KÖNIG", "arcade", "über", "terminal", "EAST", "øst", "platform", "Tower", "lÅNG", "exit",
	}
	cities     = []string{"Barcor", "Dunel", "Fengar", "Holing", "Jorkir", "Lunmar", "Noros", "Pelquin", "Rossund", "Torul", "Verwick", "Yarzel"}
	regions    = []string{"North", "East", "South", "West", "Central", "Coast", "Hills", "Islands"}
	asciiWords = []string{
		"the", "screen", "shows", "new", "offers", "every", "morning", "and", "news", "at", "night", "before", "trains", "leave",
		"for", "city", "centre", "with", "fresh", "coffee", "near", "platform", "open", "until", "late", "weekend", "tickets",
		"from", "today", "only",
	}
	latinWords   = []string{"café", "crème", "brûlée", "smørrebrød", "naïve", "garçon", "señor", "für", "grün", "größe", "dès", "à"}
	emoji        = []string{"🎉", "🚆", "☕", "🎬", "🍕", "👍🏽"}
	tagWords     = []string{"24h", "indoor", "outdoor", "transit", "premium", "food", "night", "tourist", "corner", "roadside"}
	replacements = []string{"big", "très", "evening", "🌙", "x", "fjord"}
	messageWords = slices.Concat(asciiWords, latinWords)
)

type row struct{ city, region, code, text string }

func pick(rng *lib.Rng, words []string) string { return words[rng.Below(len(words))] }

func pickMany(rng *lib.Rng, words []string, count int) []string {
	picked := make([]string, count)
	for i := range picked {
		picked[i] = pick(rng, words)
	}
	return picked
}

func makeMessage(rng *lib.Rng) string {
	var message strings.Builder
	for range 10 + rng.Below(12) {
		kind := rng.Below(12)
		words := asciiWords
		if kind == 0 {
			words = emoji
		} else if kind <= 3 {
			words = latinWords
		}
		message.WriteString(pick(rng, words))
		if rng.Below(6) == 0 {
			message.WriteByte(' ')
		}
		message.WriteByte(' ')
	}
	return strings.TrimRight(message.String(), " ")
}

func makeLine(rng *lib.Rng, n int) string {
	code := fmt.Sprintf("SCR-%d", n*7+rng.Below(7))
	name := strings.Join(pickMany(rng, nameWords, 2+rng.Below(4)), " ")
	city := pick(rng, cities)
	place := city + ", " + pick(rng, regions)
	message := makeMessage(rng)
	tags := strings.Join(pickMany(rng, tagWords, rng.Below(6)), ", ")
	fields := []string{code, name, place, message, tags}
	for i, field := range fields {
		before := strings.Repeat(" ", rng.Below(3))
		fields[i] = before + field + strings.Repeat(" ", rng.Below(3))
	}
	return strings.Join(fields, ";")
}

func makeText(rng *lib.Rng) string {
	lines := make([]string, lineCount)
	for n := range lines {
		lines[n] = makeLine(rng, n)
	}
	return strings.Join(lines, "\n")
}

// titleCase changes only ASCII letters.
func titleCase(text string) string {
	startsWord := true
	return strings.Map(func(r rune) rune {
		if startsWord && r >= 'a' && r <= 'z' {
			r += 'A' - 'a'
		} else if !startsWord && r >= 'A' && r <= 'Z' {
			r += 'a' - 'A'
		}
		startsWord = r == ' '
		return r
	}, text)
}

// truncate counts code points.
func truncate(text string, limit int) string {
	count := 0
	for at := range text {
		if count == limit {
			return text[:at] + "…"
		}
		count++
	}
	return text
}

func compareRows(a, b row) int {
	return cmp.Or(strings.Compare(a.city, b.city), strings.Compare(a.region, b.region), strings.Compare(a.code, b.code))
}

func tidyMessage(message, word, replacement string, limit int) string {
	words := strings.Fields(strings.ReplaceAll(message, word, replacement))
	slices.Reverse(words)
	return truncate(strings.Join(words, " "), limit)
}

func splitTrimmed(text, separator string) []string {
	parts := strings.Split(text, separator)
	for i, part := range parts {
		parts[i] = strings.TrimSpace(part)
	}
	return parts
}

func main() {
	texts := make([]string, textCount)
	for t := range texts {
		texts[t] = makeText(lib.NewRng(uint32(t + 1)))
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		text := texts[rng.Below(textCount)]
		word := pick(rng, messageWords)
		replacement := pick(rng, replacements)
		limit := 30 + rng.Below(60)

		messagesWithWord := 0
		lines := strings.Split(text, "\n")
		rows := make([]row, len(lines))
		for n, line := range lines {
			fields := splitTrimmed(line, ";")
			code := fields[0][4:]
			code = strings.Repeat("0", max(codeWidth-len(code), 0)) + code
			name := fmt.Sprintf("%-32s", titleCase(fields[1]))
			city, region, _ := strings.Cut(fields[2], ",")
			region = strings.TrimSpace(region)
			message := fields[3]
			if strings.Contains(message, word) {
				messagesWithWord++
			}
			tidied := tidyMessage(message, word, replacement, limit)
			tags := strings.Join(splitTrimmed(fields[4], ","), "|")
			rows[n] = row{city, region, code, strings.Join([]string{code, name, tidied, tags}, ";")}
		}
		slices.SortFunc(rows, compareRows)
		var output []string
		city, region := "", ""
		for _, r := range rows {
			if r.city != city || r.region != region {
				city, region = r.city, r.region
				output = append(output, "# "+region+"/"+city)
			}
			output = append(output, r.text)
		}

		hash := lib.NewHash()
		hash.AddInt(strings.Count(text, word))
		hash.AddInt(messagesWithWord)
		result := strings.Join(output, "\n")
		if i%8 == 7 {
			hash.AddBytes([]byte(result))
		} else {
			hash.AddInt(len(result))
		}
		return hash.Value()
	})
}
