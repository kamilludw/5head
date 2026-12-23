package main

import (
	"errors"
	"fmt"
	"log"
	"slices"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

const (
	expressions   = 6_000
	instants      = 6
	fires         = 5
	lastInstant   = 60_000_000
	searchYears   = 10
	minutesPerDay = 1440
	damage        = "?x-/,*9 "
)

type field struct {
	min, max int
	names    []string
}

var fields = [5]field{
	{min: 0, max: 59},
	{min: 0, max: 23},
	{min: 1, max: 31},
	{min: 1, max: 12, names: []string{"JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"}},
	{min: 0, max: 7, names: []string{"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"}},
}

// daysFromCivil returns the day number of a date. Years start in March here, which puts the leap day last.
func daysFromCivil(year, month, day int) int {
	if month <= 2 {
		year--
	}
	monthsSinceMarch := (month + 9) % 12
	leapDays := year/4 - year/100 + year/400
	return 365*year + leapDays + (153*monthsSinceMarch+2)/5 + day - 1 - 719_468
}

// civilFromDays is the inverse of daysFromCivil, for days from 1970 on.
func civilFromDays(dayNumber int) (year, month, day int) {
	shifted := dayNumber + 719_468
	era := shifted / 146_097
	dayOfEra := shifted % 146_097
	yearOfEra := (dayOfEra - dayOfEra/1460 + dayOfEra/36_524 - dayOfEra/146_096) / 365
	dayOfYear := dayOfEra - (365*yearOfEra + yearOfEra/4 - yearOfEra/100)
	monthsSinceMarch := (5*dayOfYear + 2) / 153
	year = era*400 + yearOfEra
	month = monthsSinceMarch + 3
	if month > 12 {
		month -= 12
		year++
	}
	return year, month, dayOfYear - (153*monthsSinceMarch+2)/5 + 1
}

func daysInMonth(year, month int) int {
	switch month {
	case 2:
		if year%4 == 0 && (year%100 != 0 || year%400 == 0) {
			return 29
		}
		return 28
	case 4, 6, 9, 11:
		return 30
	}
	return 31
}

type errorKind int

const (
	fieldCount errorKind = iota
	badValue
	outOfRange
	reversedRange
	badStep
)

type cronError struct {
	kind  errorKind
	field int
}

func (e *cronError) Error() string { return fmt.Sprintf("error %d in field %d", e.kind, e.field) }

// schedule holds the values of each field, ascending.
type schedule struct {
	minutes, hours, days, months []int
	weekdays                     []int // 0 is Sunday
	eitherDay                    bool  // whether a matching day of the month or a matching weekday is enough
}

func parseNumber(text string) (int, bool) {
	n, err := strconv.ParseUint(text, 10, 32)
	return int(n), err == nil
}

func parseValue(text string, index int) (int, error) {
	f := &fields[index]
	value, ok := parseNumber(text)
	if !ok {
		name := slices.IndexFunc(f.names, func(name string) bool { return strings.EqualFold(name, text) })
		if name < 0 {
			return 0, &cronError{badValue, index}
		}
		value = f.min + name
	}
	if value < f.min || value > f.max {
		return 0, &cronError{outOfRange, index}
	}
	return value, nil
}

func parseItem(text string, index int) (from, to, step int, err error) {
	rangeText, stepText, hasStep := strings.Cut(text, "/")
	from, to, step = fields[index].min, fields[index].max, 1
	if rangeText != "*" {
		first, last, isRange := strings.Cut(rangeText, "-")
		if from, err = parseValue(first, index); err != nil {
			return 0, 0, 0, err
		}
		if isRange {
			if to, err = parseValue(last, index); err != nil {
				return 0, 0, 0, err
			}
		} else if !hasStep {
			to = from
		}
		if from > to {
			return 0, 0, 0, &cronError{reversedRange, index}
		}
	}
	if hasStep {
		var ok bool
		if step, ok = parseNumber(stepText); !ok || step == 0 {
			return 0, 0, 0, &cronError{badStep, index}
		}
	}
	return from, to, step, nil
}

func parseField(text string, index int) ([]int, error) {
	allowed := make([]bool, fields[index].max+1)
	for _, item := range strings.Split(text, ",") {
		from, to, step, err := parseItem(item, index)
		if err != nil {
			return nil, err
		}
		for value := from; value <= to; value += step {
			allowed[value] = true
		}
	}
	var values []int
	for value, isAllowed := range allowed {
		if isAllowed {
			values = append(values, value)
		}
	}
	return values, nil
}

// foldSunday turns 7 into 0: Sunday is both in an expression, and 0 from here on.
func foldSunday(weekdays []int) []int {
	last := len(weekdays) - 1
	if weekdays[last] != 7 {
		return weekdays
	}
	rest := weekdays[:last]
	if len(rest) > 0 && rest[0] == 0 {
		return rest
	}
	return append([]int{0}, rest...)
}

func parseCron(expression string) (*schedule, error) {
	texts := strings.Split(expression, " ")
	if len(texts) != len(fields) {
		return nil, &cronError{fieldCount, 0}
	}
	var values [len(fields)][]int
	for index, text := range texts {
		var err error
		if values[index], err = parseField(text, index); err != nil {
			return nil, err
		}
	}
	return &schedule{
		minutes:   values[0],
		hours:     values[1],
		days:      values[2],
		months:    values[3],
		weekdays:  foldSunday(values[4]),
		eitherDay: !strings.HasPrefix(texts[2], "*") && !strings.HasPrefix(texts[4], "*"),
	}, nil
}

// nextTime returns the first matching minute of the day that is not before from.
func (s *schedule) nextTime(from int) (int, bool) {
	hour := from / 60
	if slices.Contains(s.hours, hour) {
		if at := slices.IndexFunc(s.minutes, func(m int) bool { return m >= from%60 }); at >= 0 {
			return hour*60 + s.minutes[at], true
		}
	}
	if at := slices.IndexFunc(s.hours, func(h int) bool { return h > hour }); at >= 0 {
		return s.hours[at]*60 + s.minutes[0], true
	}
	return 0, false
}

// nextDay returns the first matching day that is not before from.
func (s *schedule) nextDay(from int) (int, bool) {
	year, month, day := civilFromDays(from)
	lastYear := year + searchYears
	for year <= lastYear {
		if slices.Contains(s.months, month) {
			beforeMonth := daysFromCivil(year, month, 1) - 1
			length := daysInMonth(year, month)
			for ; day <= length; day++ {
				inDays := slices.Contains(s.days, day)
				// 1970-01-01 was a Thursday.
				inWeekdays := slices.Contains(s.weekdays, (beforeMonth+day+4)%7)
				if inDays && inWeekdays || s.eitherDay && (inDays || inWeekdays) {
					return beforeMonth + day, true
				}
			}
		}
		day = 1
		month++
		if month > 12 {
			month = 1
			year++
		}
	}
	return 0, false
}

func (s *schedule) nextFire(after int) (int, bool) {
	start := after + 1
	today := start / minutesPerDay
	time, hasTime := s.nextTime(start % minutesPerDay)
	from := today
	if !hasTime {
		from++
	}
	day, ok := s.nextDay(from)
	if !ok {
		return 0, false
	}
	if day != today {
		time = s.hours[0]*60 + s.minutes[0]
	}
	return day*minutesPerDay + time, true
}

func drawField(rng *lib.Rng, f *field) string {
	kind := rng.Below(8)
	named := rng.Below(2) == 0
	drawValue := func() int { return f.min + rng.Below(f.max-f.min+1) }
	write := func(value int) string {
		if named && value-f.min < len(f.names) {
			return f.names[value-f.min]
		}
		return strconv.Itoa(value)
	}
	switch {
	case kind < 3:
		return "*"
	case kind == 3:
		return fmt.Sprintf("*/%d", 2+rng.Below(14))
	case kind == 4:
		value := write(drawValue())
		return fmt.Sprintf("%s/%d", value, 2+rng.Below(6))
	}
	items := make([]string, 1+rng.Below(3))
	for n := range items {
		shape := rng.Below(4)
		a := drawValue()
		if shape < 2 {
			items[n] = write(a)
			continue
		}
		b := drawValue()
		items[n] = fmt.Sprintf("%s-%s", write(min(a, b)), write(max(a, b)))
		if shape == 3 {
			items[n] += fmt.Sprintf("/%d", 2+rng.Below(6))
		}
	}
	return strings.Join(items, ",")
}

func drawExpression(rng *lib.Rng) string {
	var texts [len(fields)]string
	for index := range fields {
		texts[index] = drawField(rng, &fields[index])
	}
	text := strings.Join(texts[:], " ")
	if rng.Below(4) == 0 {
		text = strings.ToLower(text)
	}
	if rng.Below(12) == 0 {
		at := rng.Below(len(text))
		by := rng.Below(len(damage))
		text = text[:at] + damage[by:by+1] + text[at+1:]
	}
	return text
}

func hashFires(hash *lib.Hash, rng *lib.Rng, s *schedule) {
	for range instants {
		minute := rng.Below(lastInstant)
		for range fires {
			next, ok := s.nextFire(minute)
			hash.AddInt(next)
			if !ok {
				break
			}
			minute = next
		}
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range expressions {
			s, err := parseCron(drawExpression(rng))
			if err == nil {
				hashFires(hash, rng, s)
				continue
			}
			var broken *cronError
			if !errors.As(err, &broken) {
				log.Fatal(err)
			}
			hash.AddInt(int(broken.kind))
			hash.AddInt(broken.field)
		}
		return hash.Value()
	})
}
