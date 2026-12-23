package main

import (
	"fmt"
	"strings"

	lib "fivehead/lib/go"
)

var (
	levels     = []string{"DEBUG", "INFO", "WARN", "ERROR"}
	currencies = []string{"EUR", "GBP", "SEK"}
	domains    = []string{"ads.example", "cdn.example.net", "media-hub.example", "play.example.org", "signs.example.com"}
	words      = []string{
		"api", "arcade", "assets", "bright", "corner", "creative", "daily", "feed", "harbour", "live", "lobby", "market",
		"metro", "north", "panel", "plan", "report", "screen", "station", "v2",
	}
)

func pick(rng *lib.Rng, from []string) string { return from[rng.Below(len(from))] }

// The arguments of a call are evaluated from left to right, which is the order of the draws.

func makeDate(rng *lib.Rng) string {
	return fmt.Sprintf("2026-%02d-%02dT%02d:%02d:%02dZ",
		1+rng.Below(12), 1+rng.Below(28), rng.Below(24), rng.Below(60), rng.Below(60))
}

func makePage(rng *lib.Rng) string {
	var page strings.Builder
	if rng.Below(5) == 0 {
		page.WriteString("http://")
	} else {
		page.WriteString("https://")
	}
	fmt.Fprintf(&page, "%s.%s", pick(rng, words), pick(rng, domains))
	for range 1 + rng.Below(3) {
		page.WriteString("/" + pick(rng, words))
	}
	return page.String()
}

func makeURL(rng *lib.Rng) string {
	page := makePage(rng)
	parameters := make([]string, 1+rng.Below(4))
	for i := range parameters {
		parameters[i] = fmt.Sprintf("%s=%d", pick(rng, words), rng.Below(1000))
	}
	return page + "?" + strings.Join(parameters, "&")
}

func makeEmail(rng *lib.Rng) string {
	first := pick(rng, words)
	separator := "+"
	if rng.Below(2) == 0 {
		separator = "."
	}
	return fmt.Sprintf("%s%s%s@%s", first, separator, pick(rng, words), pick(rng, domains))
}

func makePrice(rng *lib.Rng) string {
	return fmt.Sprintf("%s %d.%02d", pick(rng, currencies), rng.Below(5000), rng.Below(100))
}

func makeIP(rng *lib.Rng) string {
	return fmt.Sprintf("%d.%d.%d.%d", rng.Below(300), rng.Below(300), rng.Below(300), rng.Below(300))
}

func makeTag(rng *lib.Rng) string {
	return fmt.Sprintf("#%s_%d", pick(rng, words), rng.Below(20))
}

func makeText(rng *lib.Rng) string {
	switch rng.Below(8) {
	case 0:
		return fmt.Sprintf("GET %s from %s took %d ms", makeURL(rng), makeIP(rng), rng.Below(900))
	case 1:
		return fmt.Sprintf("bid %s for %s %s %s", makePrice(rng), makeIP(rng), makeTag(rng), makeTag(rng))
	case 2:
		return fmt.Sprintf("mail from %s to %s sent", makeEmail(rng), makeEmail(rng))
	case 3:
		return fmt.Sprintf("invoice %d total %s due %s", rng.Below(100_000), makePrice(rng), makeDate(rng))
	case 4:
		return fmt.Sprintf("player %s restarted, version 4.%d.%d build %d",
			makeIP(rng), rng.Below(20), rng.Below(100), rng.Below(10_000))
	case 5:
		return fmt.Sprintf("redirect %s to %s", makePage(rng), makeURL(rng))
	case 6:
		return fmt.Sprintf("skipped #%d, not a price: EUR %d, not an address: %d@ or 1.2.3",
			rng.Below(100), rng.Below(500), rng.Below(1000))
	default:
		return fmt.Sprintf("queue has %d entries, %d screens are waiting", rng.Below(5000), rng.Below(300))
	}
}

func makeLine(rng *lib.Rng) string {
	return fmt.Sprintf("%s %s %s\n", makeDate(rng), pick(rng, levels), makeText(rng))
}
