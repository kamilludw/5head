package main

import (
	"log"
	"maps"
	"regexp"
	"slices"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

const (
	logLines  = 40_000
	lineCount = 13_000
)

var (
	datePattern  = regexp.MustCompile(`([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z`)
	urlPattern   = regexp.MustCompile(`(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)`)
	emailPattern = regexp.MustCompile(`([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)`)
	pricePattern = regexp.MustCompile(`(EUR|GBP|SEK) ([0-9]+)\.([0-9]{2})`)
	ipPattern    = regexp.MustCompile(`\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b`)
	tagPattern   = regexp.MustCompile(`#([a-z][a-z0-9_]*)`)
)

type hostUse struct{ matches, parameters, pathBytes int }

type spend struct{ matches, cents int }

func toInt(digits string) int {
	n, err := strconv.Atoi(digits)
	if err != nil {
		log.Fatal(err)
	}
	return n
}

func hashCounts(hash *lib.Hash, counts map[string]int) {
	for _, key := range slices.Sorted(maps.Keys(counts)) {
		hash.AddString(key)
		hash.AddInt(counts[key])
	}
}

func scanDates(hash *lib.Hash, text string) {
	var months [12]int
	seconds := 0
	for _, match := range datePattern.FindAllStringSubmatch(text, -1) {
		months[toInt(match[2])-1]++
		seconds += toInt(match[4])*3600 + toInt(match[5])*60 + toInt(match[6])
	}
	for _, count := range months {
		hash.AddInt(count)
	}
	hash.AddInt(seconds)
}

func scanURLs(hash *lib.Hash, text string) {
	hosts := map[string]*hostUse{}
	secure := 0
	for _, match := range urlPattern.FindAllStringSubmatch(text, -1) {
		scheme, host, path, query := match[1], match[2], match[3], match[4]
		if scheme == "https" {
			secure++
		}
		use, ok := hosts[host]
		if !ok {
			use = &hostUse{}
			hosts[host] = use
		}
		use.matches++
		use.parameters += len(strings.Split(query, "&"))
		use.pathBytes += len(path)
	}
	for _, host := range slices.Sorted(maps.Keys(hosts)) {
		use := hosts[host]
		hash.AddString(host)
		for _, n := range []int{use.matches, use.parameters, use.pathBytes} {
			hash.AddInt(n)
		}
	}
	hash.AddInt(secure)
}

func scanEmails(hash *lib.Hash, text string) {
	byDomain := map[string]int{}
	nameBytes := 0
	for _, match := range emailPattern.FindAllStringSubmatch(text, -1) {
		byDomain[match[2]]++
		nameBytes += len(match[1])
	}
	hashCounts(hash, byDomain)
	hash.AddInt(nameBytes)
}

func scanPrices(hash *lib.Hash, text string) {
	byCurrency := map[string]*spend{}
	for _, match := range pricePattern.FindAllStringSubmatch(text, -1) {
		sum, ok := byCurrency[match[1]]
		if !ok {
			sum = &spend{}
			byCurrency[match[1]] = sum
		}
		sum.matches++
		sum.cents += toInt(match[2])*100 + toInt(match[3])
	}
	for _, currency := range slices.Sorted(maps.Keys(byCurrency)) {
		sum := byCurrency[currency]
		hash.AddString(currency)
		hash.AddInt(sum.matches)
		hash.AddInt(sum.cents)
	}
}

func scanIPs(hash *lib.Hash, text string) {
	bad := 0
	for _, match := range ipPattern.FindAllStringSubmatch(text, -1) {
		address := 0
		good := true
		for _, group := range match[1:] {
			n := toInt(group)
			good = good && n < 256
			address = address<<8 + n
		}
		if good {
			hash.AddInt(address)
		} else {
			bad++
		}
	}
	hash.AddInt(bad)
}

func scanTags(hash *lib.Hash, text string) {
	tags := map[string]int{}
	for _, match := range tagPattern.FindAllStringSubmatch(text, -1) {
		tags[match[1]]++
	}
	hashCounts(hash, tags)
}

func main() {
	rng := lib.NewRng(1)
	var builder strings.Builder
	starts := []int{0}
	for range logLines {
		builder.WriteString(makeLine(rng))
		starts = append(starts, builder.Len())
	}
	logText := builder.String()

	lib.Run(func(i int) uint32 {
		first := lib.NewRng(uint32(i)).Below(logLines - lineCount + 1)
		text := logText[starts[first]:starts[first+lineCount]]
		hash := lib.NewHash()
		scanDates(hash, text)
		scanURLs(hash, text)
		scanEmails(hash, text)
		scanPrices(hash, text)
		scanIPs(hash, text)
		scanTags(hash, text)
		masked := emailPattern.ReplaceAllString(text, "***@$2")
		if i%8 == 7 {
			hash.AddBytes([]byte(masked))
		} else {
			hash.AddInt(len(masked))
		}
		return hash.Value()
	})
}
