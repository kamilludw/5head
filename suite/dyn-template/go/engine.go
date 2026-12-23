package main

import (
	"fmt"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Values are string, int, bool, []any and map[string]any.

type node interface {
	render(r *renderer)
}

type (
	textNode   string
	outputNode struct {
		path    []string
		filters []filter
	}
	eachNode struct {
		path []string
		body []node
	}
	ifNode struct {
		path    []string
		yes, no []node
	}
)

type filter func(value any) any

func parse(source string) ([]node, error) {
	p := parser{source: source}
	nodes, end, err := p.block()
	if err == nil && end != "" {
		err = fmt.Errorf("unexpected {{%s}}", end)
	}
	return nodes, err
}

type parser struct {
	source string
	pos    int
}

// block reads up to an else or closing tag and returns that tag, or "" at the end of the source.
func (p *parser) block() (nodes []node, end string, err error) {
	for {
		rest := p.source[p.pos:]
		open := strings.Index(rest, "{{")
		if open == -1 {
			if rest != "" {
				nodes = append(nodes, textNode(rest))
			}
			p.pos = len(p.source)
			return nodes, "", nil
		}
		if open > 0 {
			nodes = append(nodes, textNode(rest[:open]))
		}
		length := strings.Index(rest[open:], "}}")
		if length == -1 {
			return nil, "", fmt.Errorf("unclosed tag at %d", p.pos+open)
		}
		p.pos += open + length + 2

		tag := strings.TrimSpace(rest[open+2 : open+length])
		if tag == "else" || strings.HasPrefix(tag, "/") {
			return nodes, tag, nil
		}
		n, err := p.tag(tag)
		if err != nil {
			return nil, "", err
		}
		nodes = append(nodes, n)
	}
}

func (p *parser) tag(tag string) (node, error) {
	if rest, ok := strings.CutPrefix(tag, "#each "); ok {
		path, err := parsePath(rest)
		if err != nil {
			return nil, err
		}
		body, err := p.blockUntil("/each")
		return &eachNode{path, body}, err
	}
	if rest, ok := strings.CutPrefix(tag, "#if "); ok {
		path, err := parsePath(rest)
		if err != nil {
			return nil, err
		}
		return p.conditional(path)
	}
	return parseOutput(tag)
}

func (p *parser) blockUntil(closing string) ([]node, error) {
	nodes, end, err := p.block()
	if err == nil && end != closing {
		err = fmt.Errorf("expected {{%s}}, found {{%s}}", closing, end)
	}
	return nodes, err
}

func (p *parser) conditional(path []string) (node, error) {
	yes, end, err := p.block()
	if err != nil {
		return nil, err
	}
	switch end {
	case "/if":
		return &ifNode{path: path, yes: yes}, nil
	case "else":
		no, err := p.blockUntil("/if")
		return &ifNode{path, yes, no}, err
	default:
		return nil, fmt.Errorf("expected {{/if}}, found {{%s}}", end)
	}
}

func parsePath(text string) ([]string, error) {
	path := strings.Split(strings.TrimSpace(text), ".")
	for i, name := range path {
		if name == "" || i == 0 && name[0] == '#' {
			return nil, fmt.Errorf("bad path: %s", text)
		}
	}
	return path, nil
}

func parseOutput(tag string) (node, error) {
	parts := strings.Split(tag, "|")
	path, err := parsePath(parts[0])
	if err != nil {
		return nil, err
	}
	output := &outputNode{path: path}
	for _, text := range parts[1:] {
		f, err := parseFilter(text)
		if err != nil {
			return nil, err
		}
		output.filters = append(output.filters, f)
	}
	return output, nil
}

func parseFilter(text string) (filter, error) {
	name, arg, _ := strings.Cut(strings.TrimSpace(text), ":")
	switch name {
	case "upper":
		return func(value any) any { return strings.ToUpper(textOf(value)) }, nil
	case "money":
		return onInt(func(cents int) string { return formatMoney(cents, arg) }), nil
	case "pad":
		width, err := strconv.Atoi(arg)
		if err != nil {
			return nil, fmt.Errorf("bad filter: %s", text)
		}
		return func(value any) any { return padLeft(textOf(value), width) }, nil
	case "date":
		switch arg {
		case "day":
			return onInt(formatDay), nil
		case "time":
			return onInt(formatTime), nil
		case "iso":
			return onInt(formatISO), nil
		}
	}
	return nil, fmt.Errorf("bad filter: %s", text)
}

func onInt(format func(n int) string) filter {
	return func(value any) any {
		if n, ok := value.(int); ok {
			return format(n)
		}
		return ""
	}
}

// render lets later scopes hide the names of earlier ones.
func render(template []node, scopes ...any) string {
	r := renderer{scopes: scopes}
	r.renderAll(template)
	return r.html.String()
}

type renderer struct {
	html   strings.Builder
	scopes []any
}

func (r *renderer) renderAll(nodes []node) {
	for _, n := range nodes {
		n.render(r)
	}
}

func (n textNode) render(r *renderer) { r.html.WriteString(string(n)) }

func (n *outputNode) render(r *renderer) {
	value := r.lookup(n.path)
	if value == nil {
		return
	}
	for _, f := range n.filters {
		value = f(value)
	}
	writeEscaped(&r.html, textOf(value))
}

func (n *eachNode) render(r *renderer) {
	items, _ := r.lookup(n.path).([]any)
	for _, item := range items {
		r.scopes = append(r.scopes, item)
		r.renderAll(n.body)
		r.scopes = r.scopes[:len(r.scopes)-1]
	}
}

func (n *ifNode) render(r *renderer) {
	if isTrue(r.lookup(n.path)) {
		r.renderAll(n.yes)
	} else {
		r.renderAll(n.no)
	}
}

// lookup returns nil if there is no such value.
func (r *renderer) lookup(path []string) any {
	value := r.resolve(path[0])
	for _, name := range path[1:] {
		value = member(value, name)
	}
	return value
}

func (r *renderer) resolve(name string) any {
	if name == "this" {
		return r.scopes[len(r.scopes)-1]
	}
	for i := len(r.scopes) - 1; i >= 0; i-- {
		if value := member(r.scopes[i], name); value != nil {
			return value
		}
	}
	return nil
}

func member(value any, name string) any {
	object, _ := value.(map[string]any)
	return object[name]
}

func isTrue(value any) bool {
	switch v := value.(type) {
	case bool:
		return v
	case int:
		return v != 0
	case string:
		return v != ""
	case []any:
		return len(v) > 0
	default:
		return v != nil
	}
}

func textOf(value any) string {
	switch v := value.(type) {
	case string:
		return v
	case int:
		return strconv.Itoa(v)
	case bool:
		return strconv.FormatBool(v)
	default:
		return ""
	}
}

func padLeft(text string, width int) string {
	return strings.Repeat("0", max(width-utf8.RuneCountInString(text), 0)) + text
}

func formatMoney(cents int, currency string) string {
	var out strings.Builder
	if cents < 0 {
		out.WriteByte('-')
		cents = -cents
	}
	switch currency {
	case "EUR":
		out.WriteString("€")
	case "GBP":
		out.WriteString("£")
	default:
		out.WriteString(currency + " ")
	}
	digits := strconv.Itoa(cents / 100)
	for i := range len(digits) {
		if i > 0 && (len(digits)-i)%3 == 0 {
			out.WriteByte(',')
		}
		out.WriteByte(digits[i])
	}
	fmt.Fprintf(&out, ".%02d", cents%100)
	return out.String()
}

var (
	weekdays = []string{"Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"}
	months   = []string{"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
)

func formatTime(epochSeconds int) string {
	minutes := epochSeconds / 60
	return fmt.Sprintf("%02d:%02d", minutes/60%24, minutes%60)
}

func formatISO(epochSeconds int) string {
	year, month, day := civilDate(epochSeconds / 86_400)
	return fmt.Sprintf("%d-%02d-%02d", year, month, day)
}

func formatDay(epochSeconds int) string {
	days := epochSeconds / 86_400
	_, month, day := civilDate(days)
	return fmt.Sprintf("%s %d %s", weekdays[days%7], day, months[month-1])
}

// civilDate turns days since 1970 into a Gregorian date. It counts years from 1 March so that the leap day comes last.
func civilDate(days int) (year, month, day int) {
	z := days + 719_468
	era, dayOfEra := z/146_097, z%146_097
	leapDays := dayOfEra/1460 - dayOfEra/36_524 + dayOfEra/146_096
	yearOfEra := (dayOfEra - leapDays) / 365
	dayOfYear := dayOfEra - (365*yearOfEra + yearOfEra/4 - yearOfEra/100)
	m := (5*dayOfYear + 2) / 153
	year = era*400 + yearOfEra
	month = m + 3
	if m >= 10 {
		month = m - 9
		year++
	}
	return year, month, dayOfYear - (153*m+2)/5 + 1
}

func writeEscaped(out *strings.Builder, text string) {
	copied := 0
	for i := range len(text) {
		entity := entityOf(text[i])
		if entity == "" {
			continue
		}
		out.WriteString(text[copied:i])
		out.WriteString(entity)
		copied = i + 1
	}
	out.WriteString(text[copied:])
}

func entityOf(char byte) string {
	switch char {
	case '&':
		return "&amp;"
	case '<':
		return "&lt;"
	case '>':
		return "&gt;"
	case '"':
		return "&quot;"
	case '\'':
		return "&#39;"
	default:
		return ""
	}
}
