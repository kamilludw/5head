package main

import (
	"fmt"
	"math"
	"slices"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

type column int

const (
	colCode column = iota
	colName
	colCountry
	colCity
	colLat
	colLon
	colVenue
	colSize
	colFloor
	colImpressions
	colHours
	colTags
	columnCount
)

type frame struct {
	code, name, country, city string
	lat, lon                  float64
	venue                     string
	width, height             int
	floorCents                int
	weeklyImpressions         int
	openHour, closeHour       int
	tags                      []string
}

type errorKind int

const (
	errColumns errorKind = iota
	errMalformed
	errMissing
	errInvalid
	errDuplicate
)

type rowError struct {
	kind   errorKind
	line   int
	column column // of a missing or invalid cell
	text   string // the invalid cell, or the duplicate code
	detail int    // the number of cells found, or the first line with the code
}

// --- Parsing

type row struct {
	line      int
	cells     []string
	malformed bool
}

type state int

const (
	atStart state = iota
	inBare
	inQuotes
	closed
)

func isSpace(char byte) bool { return char == ' ' || char == '\t' || char == '\r' }

type reader struct {
	text string
	pos  int
	line int
}

func newReader(text string) *reader { return &reader{text: text, line: 1} }

// next returns the next row that is not blank.
func (r *reader) next() (row, bool) {
	for r.pos < len(r.text) {
		row := r.readRow()
		if len(row.cells) > 1 || strings.TrimSpace(row.cells[0]) != "" {
			return row, true
		}
	}
	return row{}, false
}

func (r *reader) readRow() row {
	text := r.text
	row := row{line: r.line, cells: make([]string, 0, columnCount)}
	state := atStart
	unescaped := ""
	from := r.pos
	closedAt := 0
	endCell := func(end int) {
		if state == closed {
			end = closedAt
		}
		row.cells = append(row.cells, unescaped+text[from:end])
	}
	for pos := r.pos; pos < len(text); pos++ {
		char := text[pos]
		if char == '\n' {
			r.line++
		}

		switch {
		case state == inQuotes:
			if char == '"' {
				state = closed
				closedAt = pos
			}
		case char == ',' || char == '\n':
			endCell(pos)
			if char == '\n' {
				r.pos = pos + 1
				return row
			}
			state = atStart
			unescaped = ""
			from = pos + 1
		case state == atStart:
			if char == '"' {
				state = inQuotes
				from = pos + 1
			} else if !isSpace(char) {
				state = inBare
			}
		case state == closed:
			if char == '"' && closedAt == pos-1 {
				unescaped += text[from:pos]
				state = inQuotes
				from = pos + 1
			} else if !isSpace(char) {
				row.malformed = true
			}
		}
	}
	endCell(len(text))
	row.malformed = row.malformed || state == inQuotes
	r.pos = len(text)
	return row
}

// --- Validation. A parse function gets a trimmed, non-empty cell and returns false if it is invalid.

var (
	countrySet  = setOf(lib.Countries)
	venueSet    = setOf(lib.Venues)
	tagSet      = setOf(lib.Tags)
	underscores = strings.NewReplacer(" ", "_", "-", "_")
)

func setOf(values []string) map[string]struct{} {
	set := make(map[string]struct{}, len(values))
	for _, value := range values {
		set[value] = struct{}{}
	}
	return set
}

func isDigit(char byte) bool { return char >= '0' && char <= '9' }

func parseCode(cell string) (string, bool) {
	code := strings.ToUpper(cell)
	if len(code) != 10 || !strings.HasPrefix(code, "SCR-") {
		return "", false
	}
	for i := 4; i < 10; i++ {
		if !isDigit(code[i]) {
			return "", false
		}
	}
	return code, true
}

func parseText(cell string) (string, bool) {
	return strings.Join(strings.Fields(cell), " "), true
}

func parseCountry(cell string) (string, bool) {
	country := strings.ToUpper(cell)
	if country == "UK" {
		country = "GB"
	}
	_, ok := countrySet[country]
	return country, ok
}

func parseVenue(cell string) (string, bool) {
	venue := underscores.Replace(strings.ToLower(cell))
	_, ok := venueSet[venue]
	return venue, ok
}

func parseDecimal(cell string) (float64, bool) {
	text := strings.Replace(cell, ",", ".", 1)
	digits, points := 0, 0
	for i, char := range []byte(text) {
		switch {
		case isDigit(char):
			digits++
		case char == '.':
			points++
		case char != '-' || i > 0:
			return 0, false
		}
	}
	if digits == 0 || points > 1 {
		return 0, false
	}
	value, err := strconv.ParseFloat(text, 64)
	return value, err == nil
}

func parseDegrees(limit float64) func(string) (float64, bool) {
	return func(cell string) (float64, bool) {
		degrees, ok := parseDecimal(cell)
		return degrees, ok && math.Abs(degrees) <= limit
	}
}

func parseCents(cell string) (int, bool) {
	amount, ok := parseDecimal(cell)
	return int(math.Floor(float64(amount*100) + 0.5)), ok && amount > 0
}

func parseCount(cell string) (int, bool) {
	count, digits := 0, 0
	for i := range len(cell) {
		char := cell[i]
		if isDigit(char) {
			count = count*10 + int(char-'0')
			digits++
		} else if char != ' ' && char != ',' && char != '\'' {
			return 0, false
		}
	}
	return count, digits >= 1 && digits <= 9
}

func parseSize(cell string) ([2]int, bool) {
	left, right, found := strings.Cut(strings.ToLower(cell), "x")
	width, okWidth := parseCount(left)
	height, okHeight := parseCount(right)
	return [2]int{width, height}, found && okWidth && okHeight
}

func parseHour(text string) (int, bool) {
	return parseCount(strings.TrimSuffix(text, ":00"))
}

func parseHours(cell string) ([2]int, bool) {
	if cell == "24h" {
		return [2]int{0, 24}, true
	}
	left, right, found := strings.Cut(cell, "-")
	open, okOpen := parseHour(left)
	closing, okClosing := parseHour(right)
	return [2]int{open, closing}, found && okOpen && okClosing && open < closing && closing <= 24
}

func parseTags(cell string) ([]string, bool) {
	var tags []string
	for part := range strings.SplitSeq(cell, "|") {
		tag := strings.ToLower(strings.TrimSpace(part))
		if tag == "" || slices.Contains(tags, tag) {
			continue
		}
		if _, ok := tagSet[tag]; !ok {
			return nil, false
		}
		tags = append(tags, tag)
	}
	slices.Sort(tags)
	return tags, true
}

// read returns the zero value and adds to errors if the cell is faulty.
func read[T any](r *row, col column, errors *[]rowError, parse func(string) (T, bool)) T {
	var zero T
	text := strings.TrimSpace(r.cells[col])
	if text == "" {
		*errors = append(*errors, rowError{kind: errMissing, line: r.line, column: col})
		return zero
	}
	value, ok := parse(text)
	if !ok {
		*errors = append(*errors, rowError{kind: errInvalid, line: r.line, column: col, text: text})
		return zero
	}
	return value
}

// normalise returns false if the row is faulty; then errors has the reasons.
func normalise(r *row, errors *[]rowError) (frame, bool) {
	if r.malformed {
		*errors = append(*errors, rowError{kind: errMalformed, line: r.line})
		return frame{}, false
	}
	if len(r.cells) != int(columnCount) {
		*errors = append(*errors, rowError{kind: errColumns, line: r.line, detail: len(r.cells)})
		return frame{}, false
	}
	before := len(*errors)
	f := frame{
		code:    read(r, colCode, errors, parseCode),
		name:    read(r, colName, errors, parseText),
		country: read(r, colCountry, errors, parseCountry),
		city:    read(r, colCity, errors, parseText),
		lat:     read(r, colLat, errors, parseDegrees(90)),
		lon:     read(r, colLon, errors, parseDegrees(180)),
		venue:   read(r, colVenue, errors, parseVenue),
	}
	size := read(r, colSize, errors, parseSize)
	f.width, f.height = size[0], size[1]
	f.floorCents = read(r, colFloor, errors, parseCents)
	f.weeklyImpressions = read(r, colImpressions, errors, parseCount)
	hours := read(r, colHours, errors, parseHours)
	f.openHour, f.closeHour = hours[0], hours[1]
	if strings.TrimSpace(r.cells[colTags]) != "" {
		f.tags = read(r, colTags, errors, parseTags)
	}
	return f, len(*errors) == before
}

func ingest(text string) ([]frame, []rowError) {
	reader := newReader(text)
	var frames []frame
	var errors []rowError
	lineOf := map[string]int{}
	for row, ok := reader.next(); ok; row, ok = reader.next() {
		f, ok := normalise(&row, &errors)
		if !ok {
			continue
		}
		if firstLine, ok := lineOf[f.code]; ok {
			errors = append(errors, rowError{kind: errDuplicate, line: row.line, text: f.code, detail: firstLine})
			continue
		}
		lineOf[f.code] = row.line
		frames = append(frames, f)
	}
	return frames, errors
}

// --- The feed

// invalid has a bad value for each column.
var invalid = [columnCount]string{"SCR-12A4", " ", "XX", " ", "91.5", "n/a", "billboard", "1080*1920", "-1.50", "12k", "22:00-06:00", "food|disco"}

// decimal writes units as a decimal number with that many places.
func decimal(units, places int, point string) string {
	sign := ""
	if units < 0 {
		sign = "-"
		units = -units
	}
	digits := fmt.Sprintf("%0*d", places+1, units)
	split := len(digits) - places
	return sign + digits[:split] + point + digits[split:]
}

func thousands(n int, separator string) string {
	if n < 1000 {
		return strconv.Itoa(n)
	}
	return fmt.Sprintf("%d%s%03d", n/1000, separator, n%1000)
}

func messyName(s *lib.Screen, style int) string {
	switch style {
	case 0, 1:
		return fmt.Sprintf(`%s, "The %s" side`, s.Name, s.City)
	case 2:
		return s.Name + "   rear"
	case 3:
		return s.Name + "\nLevel 2"
	default:
		return s.Name
	}
}

func messyVenue(venue string, style int) string {
	switch style {
	case 0:
		return strings.ToUpper(venue)
	case 1:
		return strings.ReplaceAll(venue, "_", " ")
	case 2:
		return strings.ReplaceAll(venue, "_", "-")
	default:
		return venue
	}
}

func messyHours(open, closing int, short bool) string {
	if !short {
		return fmt.Sprintf("%02d:00-%d:00", open, closing)
	}
	if open == 0 {
		return "24h"
	}
	return fmt.Sprintf("%d-%d", open, closing)
}

func pick(rng *lib.Rng, from ...string) string { return from[rng.Below(len(from))] }

func writeValues(s *lib.Screen, rng *lib.Rng) []string {
	lower := rng.Below(10) == 0
	point := pick(rng, ",", ".", ".")
	code, country := s.Code, s.Country
	if country == "GB" {
		country = "UK"
	}
	if lower {
		code, country = strings.ToLower(code), strings.ToLower(country)
	}
	return []string{
		code,
		messyName(s, rng.Below(20)),
		country,
		s.City,
		decimal(int(math.Floor(float64(s.Lat*1e6)+0.5)), 6, point),
		decimal(int(math.Floor(float64(s.Lon*1e6)+0.5)), 6, point),
		messyVenue(s.Venue, rng.Below(4)),
		fmt.Sprintf("%d%s%d", s.Width, pick(rng, "x", " X "), s.Height),
		decimal(s.FloorCents, 2, point),
		thousands(s.WeeklyImpressions, pick(rng, "", ",", " ", "'")),
		messyHours(s.OpenHour, s.CloseHour, rng.Below(2) == 0),
		strings.Join(s.Tags, pick(rng, "|", " | ")),
	}
}

func writeCell(value string, col int, rng *lib.Rng) string {
	fault := rng.Below(300)
	if fault == 0 {
		return ""
	}
	cell := value
	if fault == 1 {
		cell = invalid[col]
	}
	style := rng.Below(20)
	if style < 2 || strings.ContainsAny(cell, ",\"\n") {
		cell = `"` + strings.ReplaceAll(cell, `"`, `""`) + `"`
	}
	if style == 1 || style == 2 {
		cell = "  " + cell + " "
	}
	return cell
}

func writeRow(s *lib.Screen, rng *lib.Rng) string {
	cells := writeValues(s, rng)
	for col, value := range cells {
		cells[col] = writeCell(value, col, rng)
	}
	switch rng.Below(400) {
	case 0:
		cells = cells[:len(cells)-1]
	case 1:
		cells = append(cells, "x")
	case 2:
		cells[colName] = `"Old" Town Hall`
	}
	return strings.Join(cells, ",") + pick(rng, "\n", "\r\n", "\r\n")
}

type feed struct {
	text   string
	starts []int // where each frame's first row starts
}

func makeFeed() feed {
	rng := lib.NewRng(77)
	pool := lib.MakePool(20_000, 2)
	var text strings.Builder
	starts := make([]int, len(pool))
	for i := range pool {
		starts[i] = text.Len()
		text.WriteString(writeRow(&pool[i], rng))
		if rng.Below(25) == 0 {
			text.WriteString(writeRow(&pool[rng.Below(i+1)], rng))
		}
		if rng.Below(50) == 0 {
			text.WriteString(pick(rng, "\n", "  \r\n"))
		}
	}
	text.WriteString(`SCR-999999,"Harbour Street 1`)
	return feed{text.String(), starts}
}

// --- Hashing

func hashError(hash *lib.Hash, e *rowError) {
	hash.AddInt(int(e.kind))
	hash.AddInt(e.line)
	switch e.kind {
	case errColumns:
		hash.AddInt(e.detail)
	case errMissing:
		hash.AddInt(int(e.column))
	case errInvalid:
		hash.AddInt(int(e.column))
		hash.AddString(e.text)
	case errDuplicate:
		hash.AddString(e.text)
		hash.AddInt(e.detail)
	}
}

func hashFrame(hash *lib.Hash, f *frame, withText bool) {
	hash.AddFloat(f.lat)
	hash.AddFloat(f.lon)
	for _, n := range []int{f.width, f.height, f.floorCents, f.weeklyImpressions, f.openHour, f.closeHour, len(f.tags)} {
		hash.AddInt(n)
	}
	if withText {
		for _, text := range append([]string{f.code, f.name, f.country, f.city, f.venue}, f.tags...) {
			hash.AddString(text)
		}
	}
}

func main() {
	feed := makeFeed()

	lib.Run(func(i int) uint32 {
		skipped := lib.NewRng(uint32(i)).Below(5000)
		frames, errors := ingest(feed.text[feed.starts[skipped]:])
		hash := lib.NewHash()
		hash.AddInt(len(frames))
		for n := range frames {
			hashFrame(hash, &frames[n], n%8 == 0)
		}
		hash.AddInt(len(errors))
		for n := range errors {
			hashError(hash, &errors[n])
		}
		return hash.Value()
	})
}
