package main

import (
	"encoding/json/v2"
	"fmt"
	"log"
	"math"
	"os"
	"slices"
	"strconv"
	"strings"
)

const daysBefore1970 = 719_162

var (
	currencies         = []string{"DKK", "EUR", "GBP", "NOK", "PLN", "SEK"}
	countryCodes       = []string{"BE", "DK", "ES", "FI", "GB", "IE", "NL", "NO", "PL", "SE"}
	venueCodes         = []string{"airport", "bus_shelter", "cinema", "gym", "mall", "metro", "office", "pub", "rail", "retail", "street", "supermarket"}
	campaignProperties = []string{"id", "advertiser", "start", "end", "budgetCents", "dailyCapCents", "maxCpmCents", "countries", "venues", "hours", "creatives"}
)

type object = map[string]any

type finding struct{ path, message string }

// campaign holds what the report needs. Without the matching has flag, days and budgetCents are unknown.
type campaign struct {
	id          string
	days        int
	hasDays     bool
	budgetCents int
	hasBudget   bool
	countries   []string
	creatives   []string
	isValid     bool
}

// reader reads values out of generic JSON. A value that is missing or wrong is reported and comes back not ok.
type reader struct{ errors, warnings []finding }

func (r *reader) error(path, format string, args ...any) {
	r.errors = append(r.errors, finding{path, fmt.Sprintf(format, args...)})
}

func (r *reader) warn(path, format string, args ...any) {
	r.warnings = append(r.warnings, finding{path, fmt.Sprintf(format, args...)})
}

func (r *reader) object(value any, path string, properties []string) (object, bool) {
	o, ok := value.(object)
	if !ok {
		r.error(path, "must be an object")
		return nil, false
	}
	for key := range o {
		if !slices.Contains(properties, key) {
			r.warn(path+"."+key, "is not a known property")
		}
	}
	return o, true
}

func (r *reader) integer(parent object, key, path string, low, high int) (int, bool) {
	path += "." + key
	value, ok := parent[key]
	if !ok {
		r.error(path, "is missing")
		return 0, false
	}
	number, ok := value.(float64)
	if !ok || number != math.Trunc(number) {
		r.error(path, "must be a whole number")
		return 0, false
	}
	n := int(number)
	if n < low || n > high {
		r.error(path, "must be from %d to %d, not %d", low, high, n)
		return 0, false
	}
	return n, true
}

func (r *reader) text(parent object, key, path string) (string, bool) {
	path += "." + key
	value, ok := parent[key]
	if !ok {
		r.error(path, "is missing")
		return "", false
	}
	text, _ := value.(string)
	if text == "" {
		r.error(path, "must be a text that is not empty")
		return "", false
	}
	return text, true
}

// id reads an id that is not in taken yet, and adds it.
func (r *reader) id(parent object, path string, taken map[string]bool) (string, bool) {
	id, ok := r.text(parent, "id", path)
	if !ok {
		return "", false
	}
	if strings.ContainsFunc(id, func(c rune) bool { return !isIDChar(c) }) {
		r.error(path+".id", "may only have a-z, 0-9 and hyphens")
		return "", false
	}
	if taken[id] {
		r.error(path+".id", "%q is taken", id)
	}
	taken[id] = true
	return id, true
}

// date returns days since 1970-01-01.
func (r *reader) date(parent object, key, path string) (int, bool) {
	text, ok := r.text(parent, key, path)
	if !ok {
		return 0, false
	}
	days, ok := parseDate(text)
	if !ok {
		r.error(path+"."+key, "%q is not a date", text)
	}
	return days, ok
}

func (r *reader) list(parent object, key, path string) []any {
	path += "." + key
	value, ok := parent[key]
	if !ok {
		r.error(path, "is missing")
		return nil
	}
	list, _ := value.([]any)
	if len(list) == 0 {
		r.error(path, "must be a list that is not empty")
	}
	return list
}

// names returns the entries of a list that isKnown accepts, without repeats.
func (r *reader) names(parent object, key, path string, isKnown func(string) bool) []string {
	var names []string
	for i, value := range r.list(parent, key, path) {
		at := fmt.Sprintf("%s.%s[%d]", path, key, i)
		name, ok := value.(string)
		switch {
		case !ok:
			r.error(at, "must be a text")
		case !isKnown(name):
			r.error(at, "%q is unknown", name)
		case slices.Contains(names, name):
			r.error(at, "%q is there twice", name)
		default:
			names = append(names, name)
		}
	}
	return names
}

func isIDChar(c rune) bool {
	return c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-'
}

// parseDate returns days since 1970-01-01 if text is a real date written as YYYY-MM-DD.
func parseDate(text string) (int, bool) {
	if len(text) != 10 || text[4] != '-' || text[7] != '-' {
		return 0, false
	}
	digits := text[:4] + text[5:7] + text[8:]
	if strings.ContainsFunc(digits, func(c rune) bool { return c < '0' || c > '9' }) {
		return 0, false
	}
	number, err := strconv.Atoi(digits)
	if err != nil {
		return 0, false
	}
	year, month, day := number/10_000, number/100%100, number%100
	if month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month) {
		return 0, false
	}
	days := day - 1
	for m := 1; m < month; m++ {
		days += daysInMonth(year, m)
	}
	past := year - 1
	return days + past*365 + past/4 - past/100 + past/400 - daysBefore1970, true
}

func daysInMonth(year, month int) int {
	switch month {
	case 2:
		if year%4 == 0 && year%100 != 0 || year%400 == 0 {
			return 29
		}
		return 28
	case 4, 6, 9, 11:
		return 30
	default:
		return 31
	}
}

func readCreative(r *reader, value any, path string, taken map[string]bool) string {
	creative, ok := r.object(value, path, []string{"id", "width", "height", "seconds"})
	if !ok {
		return ""
	}
	id, _ := r.id(creative, path, taken)
	r.integer(creative, "width", path, 1, 7680)
	r.integer(creative, "height", path, 1, 7680)
	r.integer(creative, "seconds", path, 5, 60)
	return id
}

func readCampaign(r *reader, value any, path string, taken, creativeIDs map[string]bool) campaign {
	errorsBefore := len(r.errors)
	o, ok := r.object(value, path, campaignProperties)
	if !ok {
		return campaign{}
	}
	var c campaign
	c.id, _ = r.id(o, path, taken)
	r.text(o, "advertiser", path)

	start, hasStart := r.date(o, "start", path)
	end, hasEnd := r.date(o, "end", path)
	if hasStart && hasEnd {
		if end < start {
			r.error(path+".end", "is before the start")
		} else {
			c.days, c.hasDays = end-start+1, true
		}
	}

	c.budgetCents, c.hasBudget = r.integer(o, "budgetCents", path, 1, 1_000_000_000)
	highestCap := 1_000_000_000
	if c.hasBudget {
		highestCap = c.budgetCents
	}
	dailyCapCents, hasCap := r.integer(o, "dailyCapCents", path, 1, highestCap)
	if c.hasBudget && hasCap && c.hasDays && dailyCapCents*c.days < c.budgetCents {
		r.warn(path+".dailyCapCents", "allows only %s of %s to be spent", formatCents(dailyCapCents*c.days), formatCents(c.budgetCents))
	}
	r.integer(o, "maxCpmCents", path, 50, 10_000)

	c.countries = r.names(o, "countries", path, func(name string) bool { return slices.Contains(countryCodes, name) })
	r.names(o, "venues", path, func(name string) bool { return slices.Contains(venueCodes, name) })
	if hours, ok := r.object(o["hours"], path+".hours", []string{"from", "to"}); ok {
		from, _ := r.integer(hours, "from", path+".hours", 0, 23)
		r.integer(hours, "to", path+".hours", from+1, 24)
	}
	c.creatives = r.names(o, "creatives", path, func(name string) bool { return creativeIDs[name] })
	c.isValid = len(r.errors) == errorsBefore
	return c
}

func formatCents(cents int) string {
	whole := strconv.Itoa(cents / 100)
	groups := ""
	for len(whole) > 3 {
		groups = "," + whole[len(whole)-3:] + groups
		whole = whole[:len(whole)-3]
	}
	return fmt.Sprintf("%s%s.%02d", whole, groups, cents%100)
}

func writeFindings(out *strings.Builder, title string, findings []finding) {
	lines := make([]string, len(findings))
	for i, f := range findings {
		lines[i] = fmt.Sprintf("  %-32s %s\n", f.path, f.message)
	}
	slices.Sort(lines)
	fmt.Fprintf(out, "%s (%d)\n%s\n", title, len(findings), strings.Join(lines, ""))
}

func writeCampaign(out *strings.Builder, c campaign) {
	id, days, budget, status := "-", "-", "-", "has errors"
	if c.id != "" {
		id = c.id
	}
	if c.hasDays {
		days = strconv.Itoa(c.days)
	}
	if c.hasBudget {
		budget = formatCents(c.budgetCents)
	}
	if c.isValid {
		status = "ok"
	}
	fmt.Fprintf(out, "  %-24s %4s %14s  %-10s  %s\n", id, days, budget, status, strings.Join(c.countries, " "))
}

func validate(config any) string {
	r := &reader{}
	root, _ := r.object(config, "config", []string{"version", "currency", "creatives", "campaigns"})
	r.integer(root, "version", "config", 1, 1)
	currency, ok := r.text(root, "currency", "config")
	if ok && !slices.Contains(currencies, currency) {
		r.error("config.currency", "%q is unknown", currency)
	}

	creativeIDs := map[string]bool{}
	var creatives []string
	for i, value := range r.list(root, "creatives", "config") {
		creatives = append(creatives, readCreative(r, value, fmt.Sprintf("creatives[%d]", i), creativeIDs))
	}
	campaignIDs := map[string]bool{}
	var campaigns []campaign
	for i, value := range r.list(root, "campaigns", "config") {
		campaigns = append(campaigns, readCampaign(r, value, fmt.Sprintf("campaigns[%d]", i), campaignIDs, creativeIDs))
	}

	used := map[string]bool{}
	validCount, total := 0, 0
	for _, c := range campaigns {
		for _, id := range c.creatives {
			used[id] = true
		}
		if c.isValid {
			validCount++
			total += c.budgetCents
		}
	}
	for i, id := range creatives {
		if id != "" && !used[id] {
			r.warn(fmt.Sprintf("creatives[%d]", i), "%q is not used", id)
		}
	}

	var out strings.Builder
	fmt.Fprintf(&out, "%d creatives, %d campaigns\n\n", len(creatives), len(campaigns))
	writeFindings(&out, "Errors", r.errors)
	writeFindings(&out, "Warnings", r.warnings)
	fmt.Fprintf(&out, "Campaigns\n  %-24s days %14s  %-10s  countries\n", "id", "budget", "status")
	for _, c := range campaigns {
		writeCampaign(&out, c)
	}
	fmt.Fprintf(&out, "\n%d of %d campaigns are ok, with a budget of %s %s\n", validCount, len(campaigns), formatCents(total), currency)
	return out.String()
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 2 {
		log.Fatal("usage: cli-validate <file>")
	}
	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		log.Fatal(err)
	}
	var config any
	if err := json.Unmarshal(data, &config); err != nil {
		log.Fatal(err)
	}
	fmt.Print(validate(config))
}
