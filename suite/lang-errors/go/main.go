package main

import (
	"errors"
	"fmt"
	"math"
	"slices"
	"strings"

	lib "fivehead/lib/go"
)

const (
	lineCount     = 100_000
	linesPerRound = 80_000
	logged        = 20
)

var unknownVenues = []string{"kiosk", "library", "museum", "harbour"}

type field int

const (
	fieldCode field = iota
	fieldSize
	fieldHours
	fieldFloor
	fieldPosition
	fieldVenue
	fieldCount
)

func (f field) String() string {
	return [...]string{"code", "size", "hours", "floor", "position", "venue"}[f]
}

type size struct{ width, height int }

// hours are in minutes after midnight.
type hours struct{ opens, closes int }

// position is in 1/10,000 degree.
type position struct{ latitude, longitude int }

type record struct {
	id         int
	size       size
	hours      hours
	floorCents int
	position   position
	venue      int
}

// The errors below say what is wrong with a value; which field it belongs to is known one level up.

var errMissing = errors.New("missing")

type malformedError struct{ text string }

func (e *malformedError) Error() string { return fmt.Sprintf("cannot read %q", e.text) }

type outOfRangeError struct{ value, min, max int }

func (e *outOfRangeError) Error() string {
	return fmt.Sprintf("%d is not between %d and %d", e.value, e.min, e.max)
}

type unknownError struct{ text string }

func (e *unknownError) Error() string { return fmt.Sprintf("unknown name %q", e.text) }

type fieldError struct {
	field field
	cause error
}

func (e *fieldError) Error() string { return fmt.Sprintf("%v: %v", e.field, e.cause) }
func (e *fieldError) Unwrap() error { return e.cause }

func required(fields []string, f field) (string, error) {
	if int(f) >= len(fields) || fields[f] == "" {
		return "", errMissing
	}
	return fields[f], nil
}

func within(value, min, max int) (int, error) {
	if value < min || value > max {
		return 0, &outOfRangeError{value, min, max}
	}
	return value, nil
}

func cut(text, separator string) (string, string, error) {
	before, after, found := strings.Cut(text, separator)
	if !found {
		return "", "", &malformedError{text}
	}
	return before, after, nil
}

func parseDigits(text string) (int, error) {
	if len(text) == 0 || len(text) > 9 {
		return 0, &malformedError{text}
	}
	value := 0
	for i := range len(text) {
		if text[i] < '0' || text[i] > '9' {
			return 0, &malformedError{text}
		}
		value = value*10 + int(text[i]-'0')
	}
	return value, nil
}

// parseDecimal returns the value in units of the last decimal: one is 10 to the power of decimals.
func parseDecimal(text string, decimals, one int) (int, error) {
	unsigned, negative := strings.CutPrefix(text, "-")
	whole, fraction, err := cut(unsigned, ".")
	if err != nil {
		return 0, err
	}
	if len(fraction) != decimals {
		return 0, &malformedError{text}
	}
	units, err := parseDigits(whole)
	if err != nil {
		return 0, err
	}
	rest, err := parseDigits(fraction)
	if err != nil {
		return 0, err
	}
	value := units*one + rest
	if negative {
		return -value, nil
	}
	return value, nil
}

func parseCode(text string) (int, error) {
	digits, found := strings.CutPrefix(text, "SCR-")
	if !found {
		return 0, &malformedError{text}
	}
	id, err := parseDigits(digits)
	if err != nil {
		return 0, err
	}
	return within(id, 1, 999_999)
}

func parseDimension(text string) (int, error) {
	pixels, err := parseDigits(text)
	if err != nil {
		return 0, err
	}
	return within(pixels, 1, 16_384)
}

func parseSize(text string) (size, error) {
	before, after, err := cut(text, "x")
	if err != nil {
		return size{}, err
	}
	width, err := parseDimension(before)
	if err != nil {
		return size{}, err
	}
	height, err := parseDimension(after)
	if err != nil {
		return size{}, err
	}
	return size{width, height}, nil
}

func parsePart(text string, max int) (int, error) {
	value, err := parseDigits(text)
	if err != nil {
		return 0, err
	}
	return within(value, 0, max)
}

func parseTime(text string) (int, error) {
	before, after, err := cut(text, ":")
	if err != nil {
		return 0, err
	}
	hour, err := parsePart(before, 24)
	if err != nil {
		return 0, err
	}
	minute, err := parsePart(after, 59)
	if err != nil {
		return 0, err
	}
	return hour*60 + minute, nil
}

func parseHours(text string) (hours, error) {
	from, to, err := cut(text, "-")
	if err != nil {
		return hours{}, err
	}
	opens, err := parseTime(from)
	if err != nil {
		return hours{}, err
	}
	closes, err := parseTime(to)
	if err != nil {
		return hours{}, err
	}
	if _, err := within(closes, opens+1, 1440); err != nil {
		return hours{}, err
	}
	return hours{opens, closes}, nil
}

func parseMoney(text string) (int, error) {
	cents, err := parseDecimal(text, 2, 100)
	if err != nil {
		return 0, err
	}
	return within(cents, 1, 100_000)
}

func parseDegrees(text string, max int) (int, error) {
	degrees, err := parseDecimal(text, 4, 10_000)
	if err != nil {
		return 0, err
	}
	return within(degrees, -max*10_000, max*10_000)
}

func parsePosition(text string) (position, error) {
	before, after, err := cut(text, ",")
	if err != nil {
		return position{}, err
	}
	latitude, err := parseDegrees(before, 90)
	if err != nil {
		return position{}, err
	}
	longitude, err := parseDegrees(after, 180)
	if err != nil {
		return position{}, err
	}
	return position{latitude, longitude}, nil
}

func parseVenue(text string) (int, error) {
	venue := slices.Index(lib.Venues, text)
	if venue == -1 {
		return 0, &unknownError{text}
	}
	return venue, nil
}

func parseField[T any](f field, fields []string, parse func(string) (T, error)) (T, error) {
	var none T
	text, err := required(fields, f)
	if err != nil {
		return none, &fieldError{f, err}
	}
	value, err := parse(text)
	if err != nil {
		return none, &fieldError{f, err}
	}
	return value, nil
}

func parseRecord(line string) (*record, error) {
	fields := strings.Split(line, ";")
	id, err := parseField(fieldCode, fields, parseCode)
	if err != nil {
		return nil, err
	}
	size, err := parseField(fieldSize, fields, parseSize)
	if err != nil {
		return nil, err
	}
	hours, err := parseField(fieldHours, fields, parseHours)
	if err != nil {
		return nil, err
	}
	floorCents, err := parseField(fieldFloor, fields, parseMoney)
	if err != nil {
		return nil, err
	}
	position, err := parseField(fieldPosition, fields, parsePosition)
	if err != nil {
		return nil, err
	}
	venue, err := parseField(fieldVenue, fields, parseVenue)
	if err != nil {
		return nil, err
	}
	return &record{id, size, hours, floorCents, position, venue}, nil
}

func formatDegrees(degrees float64) string {
	scaled := int(math.Floor(float64(degrees*10_000) + 0.5))
	sign := ""
	if scaled < 0 {
		sign, scaled = "-", -scaled
	}
	return fmt.Sprintf("%s%d.%04d", sign, scaled/10_000, scaled%10_000)
}

func writeLine(s *lib.Screen, rng *lib.Rng) string {
	opens := fmt.Sprintf("%02d:%02d", s.OpenHour, 15*rng.Below(4))
	closes := fmt.Sprintf("%02d:00", s.CloseHour)
	longitude := formatDegrees(s.Lon)
	fields := []string{
		s.Code,
		fmt.Sprintf("%dx%d", s.Width, s.Height),
		opens + "-" + closes,
		fmt.Sprintf("%d.%02d", s.FloorCents/100, s.FloorCents%100),
		formatDegrees(s.Lat) + "," + longitude,
		s.Venue,
	}
	if rng.Below(10) >= 3 {
		return strings.Join(fields, ";")
	}

	switch rng.Below(11) {
	case 0:
		fields = fields[:1+rng.Below(5)]
	case 1:
		fields[rng.Below(6)] = ""
	case 2, 3, 4:
		f := rng.Below(6)
		text := fields[f]
		at := rng.Below(len(text))
		fields[f] = text[:at] + "#" + text[at+1:]
	case 5:
		fields[fieldSize] = fmt.Sprintf("%dx%d", 20_000+rng.Below(10_000), s.Height)
	case 6:
		fields[fieldHours] = fmt.Sprintf("%d:00-%s", 25+rng.Below(75), closes)
	case 7:
		fields[fieldHours] = opens + "-00:00"
	case 8:
		whole := 90 + rng.Below(10)
		fields[fieldPosition] = fmt.Sprintf("%d.%04d,%s", whole, 1+rng.Below(9999), longitude)
	case 9:
		fields[fieldVenue] = unknownVenues[rng.Below(4)]
	default:
		fields[fieldFloor] = "0.00"
	}
	return strings.Join(fields, ";")
}

func hashRecord(hash *lib.Hash, r *record) {
	hash.AddInt(r.id)
	hash.AddInt(r.size.width)
	hash.AddInt(r.size.height)
	hash.AddInt(r.hours.opens)
	hash.AddInt(r.hours.closes)
	hash.AddInt(r.floorCents)
	hash.AddInt(r.position.latitude)
	hash.AddInt(r.position.longitude)
	hash.AddInt(r.venue)
}

const kindCount = 4

// hashCause hashes what the error carries and returns the number of its kind.
func hashCause(hash *lib.Hash, err error) int {
	var malformed *malformedError
	var outOfRange *outOfRangeError
	var unknown *unknownError
	switch {
	case errors.Is(err, errMissing):
		hash.AddInt(0)
		return 0
	case errors.As(err, &malformed):
		hash.AddInt(1)
		hash.AddString(malformed.text)
		return 1
	case errors.As(err, &outOfRange):
		hash.AddInt(2)
		hash.AddInt(outOfRange.value)
		return 2
	case errors.As(err, &unknown):
		hash.AddInt(3)
		hash.AddString(unknown.text)
		return 3
	}
	panic(err)
}

func main() {
	setup := lib.NewRng(10)
	lines := make([]string, lineCount)
	for i, s := range lib.MakePool(lineCount, 9) {
		lines[i] = writeLine(&s, setup)
	}

	lib.Run(func(i int) uint32 {
		start := lib.NewRng(uint32(i)).Below(lineCount)
		hash := lib.NewHash()
		var counts [kindCount][fieldCount]int
		written := 0
		for n := range linesPerRound {
			r, err := parseRecord(lines[(start+n)%lineCount])
			if err == nil {
				hashRecord(hash, r)
				continue
			}
			var wrong *fieldError
			if !errors.As(err, &wrong) {
				panic(err)
			}
			kind := hashCause(hash, err)
			hash.AddInt(int(wrong.field))
			counts[kind][wrong.field]++
			if written < logged {
				hash.AddString(fmt.Sprintf("line %d: %v", n, err))
				written++
			}
		}
		for _, fields := range counts {
			for _, count := range fields {
				hash.AddInt(count)
			}
		}
		return hash.Value()
	})
}
