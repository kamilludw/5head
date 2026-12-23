package main

import (
	"errors"
	"fmt"
	"log"
	"math"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

const (
	chainCount  = 1000
	poolSize    = 2000
	maxWrappers = 5
)

var (
	systems = []string{"Ad Relay", "Bits & Bids", "Réseau d'écrans", "Open <Screen> Exchange"}
	titles  = []string{
		`Summer "sale": 20% off`,
		"Café & bar",
		"Nybagt brød <hver dag>",
		"L'été arrive",
		"Kaffee für 2 €",
		"Grand opening 🎉 on Friday",
		"Winter tyres",
		"Zażółć gęślą jaźń",
	}
	advertisers = []string{"Bakery", "Corner Café", "Møbler & Lys", "Tyres > Wheels", "City Zoo", "Farmer's Market"}
	events      = []string{"start", "firstQuartile", "midpoint", "thirdQuartile", "complete"}
	lengths     = []int{10, 15, 20, 30}
	types       = []string{"video/mp4", "video/mp4", "video/webm", "image/jpeg"}
	sizes       = [][2]int{{1080, 1920}, {1920, 1080}, {768, 1366}, {1366, 768}, {1280, 720}, {540, 960}, {2160, 3840}, {3840, 2160}}
)

type request struct {
	screen     *lib.Screen
	maxBitrate int
	url        string
}

type outcome int

const (
	outcomeOK outcome = iota
	outcomeMissing
	outcomeMalformed
	outcomeEmpty
	outcomeRefused
	outcomeTooDeep
	outcomeNoMedia
)

var errorCodes = [...]int{0, 301, 100, 303, 302, 302, 403}

type play struct {
	system string
	body   *inline
	linear *linear
	media  *media
}

type resolution struct {
	outcome     outcome
	play        *play // if ok
	fault       fault // if malformed
	documents   int
	impressions []string
	trackings   []tracking
	errors      []string
}

// --- The ad server

func pick[T any](rng *lib.Rng, from []T) T { return from[rng.Below(len(from))] }

func trackURL(rng *lib.Rng, kind, id string) string {
	return fmt.Sprintf("https://track.example/%s?ad=%s&r=%x", kind, id, rng.Next())
}

func drawMedia(rng *lib.Rng, url string) media {
	kind := pick(rng, types)
	streaming := rng.Below(5) == 0
	size := pick(rng, sizes)
	bitrate := 500 + rng.Below(100)*100
	return media{kind, streaming, size[0], size[1], bitrate, fmt.Sprintf("%s?w=%d&h=%d", url, size[0], size[1])}
}

// drawAd takes the URL a wrapper points to, or "" for an inline ad.
func drawAd(rng *lib.Rng, chain, hop int, next string) *ad {
	a := &ad{id: fmt.Sprintf("%d-%d", chain, hop), system: pick(rng, systems)}
	for range rng.Below(2) {
		a.errors = append(a.errors, trackURL(rng, "error", a.id)+"&code=[ERRORCODE]")
	}
	for range 1 + rng.Below(3) {
		a.impressions = append(a.impressions, trackURL(rng, "impression", a.id))
	}
	for _, event := range events {
		a.linear.trackings = append(a.linear.trackings, tracking{event, trackURL(rng, event, a.id)})
	}
	if next != "" {
		a.body = &wrapper{next, rng.Below(20) != 0}
		return a
	}
	title := pick(rng, titles)
	advertiser := pick(rng, advertisers)
	a.body = &inline{title, advertiser, 50 + rng.Below(5000)}
	a.linear.seconds = pick(rng, lengths)
	a.linear.clickThrough = trackURL(rng, "click", a.id)
	for k := range 6 + rng.Below(8) {
		a.linear.media = append(a.linear.media, drawMedia(rng, fmt.Sprintf("https://cdn.example/%d/%d", chain, k)))
	}
	return a
}

func damage(xml string, flaw int) string {
	switch flaw {
	case 2:
		return xml[:strings.LastIndex(xml, "</Creative>")]
	case 3:
		return strings.Replace(xml, "</AdSystem>", "</AdSytem>", 1)
	case 4:
		return strings.Replace(xml, "<AdSystem>", "<AdSystem>&nbsp;", 1)
	case 5:
		return strings.Replace(xml, `bitrate="`, `bitrate="x`, 1)
	default:
		return xml
	}
}

// publish puts the documents of one chain on the server.
func publish(server map[string]string, rng *lib.Rng, pool []lib.Screen, chain, round int) request {
	urlOf := func(hop int) string {
		return fmt.Sprintf("https://ads.example/v?chain=%d&hop=%d&t=%d", chain, hop, round)
	}
	screen := &pool[rng.Below(len(pool))]
	maxBitrate := 4000 + rng.Below(8000)
	wrappers := rng.Below(4)
	if rng.Below(50) == 0 {
		wrappers = 7
	}
	flaw := rng.Below(40)
	for hop := range wrappers + 1 {
		isLast := hop == wrappers
		next := ""
		if !isLast {
			next = urlOf(hop + 1)
		}
		a := drawAd(rng, chain, hop, next)
		if isLast && flaw == 1 {
			a = nil
		}
		cdata := rng.Below(2) == 0
		references := rng.Below(2) == 0
		xml := writeDocument(a, style{cdata, references})
		if !isLast {
			server[urlOf(hop)] = xml
		} else if flaw != 0 {
			server[urlOf(hop)] = damage(xml, flaw)
		}
	}
	return request{screen, maxBitrate, urlOf(0)}
}

// --- Resolving

func distance(a, b int) int { return max(a-b, b-a) }

// pickMedia returns the playable file nearest to the screen in size, then the one with the highest bit rate, then
// the first; or nil.
func pickMedia(files []media, r *request) *media {
	var best *media
	bestDistance := math.MaxInt
	for i := range files {
		file := &files[i]
		if file.kind != "video/mp4" || file.streaming || file.bitrate > r.maxBitrate {
			continue
		}
		if (file.height > file.width) != (r.screen.Height > r.screen.Width) {
			continue
		}
		d := distance(file.width, r.screen.Width) + distance(file.height, r.screen.Height)
		if best == nil || d < bestDistance || d == bestDistance && file.bitrate > best.bitrate {
			best, bestDistance = file, d
		}
	}
	return best
}

func resolve(server map[string]string, r *request) resolution {
	var res resolution
	url := r.url
	mayFollow := true
	for res.documents <= maxWrappers {
		xml, ok := server[url]
		if !ok {
			res.outcome = outcomeMissing
			return res
		}
		res.documents++
		a, err := readDocument(xml)
		if err != nil {
			var broken *xmlError
			if !errors.As(err, &broken) {
				log.Fatal(err)
			}
			res.outcome, res.fault = outcomeMalformed, broken.fault
			return res
		}
		if a == nil {
			res.outcome = outcomeEmpty
			return res
		}
		res.impressions = append(res.impressions, a.impressions...)
		res.trackings = append(res.trackings, a.linear.trackings...)
		res.errors = append(res.errors, a.errors...)
		switch b := a.body.(type) {
		case *inline:
			file := pickMedia(a.linear.media, r)
			if file == nil {
				res.outcome = outcomeNoMedia
				return res
			}
			res.play = &play{a.system, b, &a.linear, file}
			return res
		case *wrapper:
			if !mayFollow {
				res.outcome = outcomeRefused
				return res
			}
			mayFollow = b.mayFollow
			url = b.next
		}
	}
	res.outcome = outcomeTooDeep
	return res
}

func (res *resolution) addTo(hash *lib.Hash) {
	hash.AddInt(int(res.outcome))
	hash.AddInt(res.documents)
	if res.outcome == outcomeMalformed {
		hash.AddInt(int(res.fault) + 1)
	} else {
		hash.AddInt(0)
	}
	hash.AddInt(len(res.impressions))
	for _, url := range res.impressions {
		hash.AddString(url)
	}
	hash.AddInt(len(res.trackings))
	for _, t := range res.trackings {
		hash.AddString(t.event)
		hash.AddString(t.url)
	}
	if res.play == nil {
		code := strconv.Itoa(errorCodes[res.outcome])
		hash.AddInt(len(res.errors))
		for _, url := range res.errors {
			hash.AddString(strings.Replace(url, "[ERRORCODE]", code, 1))
		}
		return
	}
	p := res.play
	hash.AddString(p.system)
	hash.AddString(p.body.title)
	hash.AddString(p.body.advertiser)
	hash.AddInt(p.body.priceCents)
	hash.AddInt(p.linear.seconds)
	hash.AddString(p.linear.clickThrough)
	hash.AddString(p.media.url)
	hash.AddInt(p.media.bitrate)
}

func main() {
	pool := lib.MakePool(poolSize, 5)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		server := map[string]string{}
		requests := make([]request, chainCount)
		for chain := range requests {
			requests[chain] = publish(server, rng, pool, chain, i)
		}
		hash := lib.NewHash()
		for r := range requests {
			res := resolve(server, &requests[r])
			res.addTo(hash)
		}
		return hash.Value()
	})
}
