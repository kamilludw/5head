package main

import (
	"cmp"
	"fmt"
	"log"
	"os"
	"slices"
	"strconv"
	"strings"
)

var statuses = []string{"ok", "failed", "skipped"}

type play struct {
	hour             int
	screen, campaign string
	shownMs, loadMs  int
	status           string
}

type screenStats struct {
	screen                 string
	plays, failed, shownMs int
}

type campaignStats struct {
	campaign       string
	plays, shownMs int
	screens        map[string]struct{}
}

type summary struct {
	lines, unreadable int
	statuses          map[string]int
	playsPerHour      [24]int
	loadsMs           []int
	screens           map[string]*screenStats
	campaigns         map[string]*campaignStats
}

func newSummary() *summary {
	return &summary{
		statuses:  map[string]int{},
		screens:   map[string]*screenStats{},
		campaigns: map[string]*campaignStats{},
	}
}

func (s *summary) add(line string) {
	s.lines++
	p, ok := parsePlay(line)
	if !ok {
		s.unreadable++
		return
	}
	s.statuses[p.status]++
	s.playsPerHour[p.hour]++
	s.loadsMs = append(s.loadsMs, p.loadMs)

	screen, ok := s.screens[p.screen]
	if !ok {
		screen = &screenStats{screen: p.screen}
		s.screens[p.screen] = screen
	}
	screen.plays++
	screen.shownMs += p.shownMs
	if p.status == "failed" {
		screen.failed++
	}

	campaign, ok := s.campaigns[p.campaign]
	if !ok {
		campaign = &campaignStats{campaign: p.campaign, screens: map[string]struct{}{}}
		s.campaigns[p.campaign] = campaign
	}
	campaign.plays++
	campaign.shownMs += p.shownMs
	campaign.screens[p.screen] = struct{}{}
}

func parsePlay(line string) (play, bool) {
	fields := strings.Split(line, " ")
	if len(fields) != 6 || len(fields[0]) != 24 {
		return play{}, false
	}
	hour, hourOK := parseWhole(fields[0][11:13])
	shownMs, shownOK := parseWhole(fields[3])
	loadMs, loadOK := parseWhole(fields[4])
	status := fields[5]
	if !hourOK || hour > 23 || !shownOK || !loadOK || !slices.Contains(statuses, status) {
		return play{}, false
	}
	return play{hour: hour, screen: fields[1], campaign: fields[2], shownMs: shownMs, loadMs: loadMs, status: status}, true
}

func parseWhole(text string) (int, bool) {
	value, err := strconv.ParseUint(text, 10, 32)
	return int(value), err == nil
}

func formatCount(n int) string {
	rest := strconv.Itoa(n)
	groups := ""
	for len(rest) > 3 {
		groups = "," + rest[len(rest)-3:] + groups
		rest = rest[:len(rest)-3]
	}
	return rest + groups
}

func formatDuration(ms int) string {
	seconds := ms / 1000
	return fmt.Sprintf("%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60)
}

// formatPercent gives one decimal, rounded half up.
func formatPercent(part, whole int) string {
	tenths := (part*2000 + whole) / (whole * 2)
	return fmt.Sprintf("%d.%d%%", tenths/10, tenths%10)
}

func (s *summary) report() string {
	var out strings.Builder
	plays := s.lines - s.unreadable
	fmt.Fprintf(&out, "%s lines, %s plays, %s unreadable\n", formatCount(s.lines), formatCount(plays), formatCount(s.unreadable))
	var counts []string
	for _, status := range statuses {
		counts = append(counts, status+" "+formatCount(s.statuses[status]))
	}
	fmt.Fprintln(&out, strings.Join(counts, ", "))

	slices.Sort(s.loadsMs)
	var percentiles []string
	for _, p := range []int{50, 90, 95, 99, 100} {
		loadMs := 0
		if plays > 0 {
			loadMs = s.loadsMs[(p*plays+99)/100-1]
		}
		percentiles = append(percentiles, fmt.Sprintf("p%d %d", p, loadMs))
	}
	fmt.Fprintf(&out, "load time in ms: %s\n", strings.Join(percentiles, ", "))

	fmt.Fprint(&out, "\nPlays per hour\n")
	busiest := max(slices.Max(s.playsPerHour[:]), 1)
	for hour, count := range s.playsPerHour {
		fmt.Fprintf(&out, "  %02d %7s %s\n", hour, formatCount(count), strings.Repeat("#", count*40/busiest))
	}

	byScreen := make([]*screenStats, 0, len(s.screens))
	totalShownMs := 0
	for _, stats := range s.screens {
		byScreen = append(byScreen, stats)
		totalShownMs += stats.shownMs
	}
	slices.SortFunc(byScreen, func(a, b *screenStats) int {
		return cmp.Or(cmp.Compare(b.shownMs, a.shownMs), cmp.Compare(a.screen, b.screen))
	})
	fmt.Fprintf(&out, "\nTop screens of %d\n", len(byScreen))
	for _, stats := range byScreen[:min(10, len(byScreen))] {
		fmt.Fprintf(&out, "  %-12s %7s plays %10s %6s\n",
			stats.screen, formatCount(stats.plays), formatDuration(stats.shownMs), formatPercent(stats.shownMs, totalShownMs))
	}

	byCampaign := make([]*campaignStats, 0, len(s.campaigns))
	for _, stats := range s.campaigns {
		byCampaign = append(byCampaign, stats)
	}
	slices.SortFunc(byCampaign, func(a, b *campaignStats) int {
		return cmp.Or(cmp.Compare(b.shownMs, a.shownMs), cmp.Compare(a.campaign, b.campaign))
	})
	fmt.Fprintf(&out, "\nTop campaigns of %d\n", len(byCampaign))
	for _, stats := range byCampaign[:min(10, len(byCampaign))] {
		fmt.Fprintf(&out, "  %-12s %7s plays %10s %6s on %d screens\n",
			stats.campaign, formatCount(stats.plays), formatDuration(stats.shownMs), formatPercent(stats.shownMs, totalShownMs), len(stats.screens))
	}

	worst := slices.DeleteFunc(byScreen, func(stats *screenStats) bool { return stats.plays < 100 })
	slices.SortFunc(worst, func(a, b *screenStats) int {
		return cmp.Or(cmp.Compare(b.failed*a.plays, a.failed*b.plays), cmp.Compare(a.screen, b.screen))
	})
	fmt.Fprint(&out, "\nLeast reliable screens\n")
	for _, stats := range worst[:min(10, len(worst))] {
		fmt.Fprintf(&out, "  %-12s %7s of %s failed, %s\n",
			stats.screen, formatCount(stats.failed), formatCount(stats.plays), formatPercent(stats.failed, stats.plays))
	}
	return out.String()
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 2 {
		log.Fatal("usage: cli-log <file>")
	}
	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		log.Fatal(err)
	}
	s := newSummary()
	for line := range strings.SplitSeq(strings.TrimSuffix(string(data), "\n"), "\n") {
		s.add(line)
	}
	fmt.Print(s.report())
}
