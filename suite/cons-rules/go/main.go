package main

import (
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"

	lib "fivehead/lib/go"
)

const (
	ruleCount = 120
	maxNumber = 1_000_000_000
)

type errorKind int

const (
	unexpectedCharacter errorKind = iota
	unterminatedString
	numberTooLarge
	unexpectedToken
	unknownField
	unknownCategory
	typeMismatch
)

type ruleError struct {
	kind errorKind
	at   int
}

func (e *ruleError) Error() string {
	names := []string{"unexpected character", "unterminated string", "number too large", "unexpected token", "unknown field", "unknown category", "type mismatch"}
	return fmt.Sprintf("%s at %d", names[e.kind], e.at)
}

type textField int

const (
	country textField = iota
	city
	venue
)

var textFieldNames = []string{"country", "city", "venue"}

func (f textField) String() string { return textFieldNames[f] }

func (f textField) read(s *lib.Screen) string {
	switch f {
	case country:
		return s.Country
	case city:
		return s.City
	default:
		return s.Venue
	}
}

type comparison int

const (
	less comparison = iota
	atMost
	greater
	atLeast
	equal
	notEqual
)

var (
	comparisonNames = []string{"<", "<=", ">", ">=", "==", "!="}
	negated         = []comparison{atLeast, greater, atMost, less, notEqual, equal}
	mirrored        = []comparison{greater, atLeast, less, atMost, equal, notEqual}
)

func (c comparison) String() string { return comparisonNames[c] }

func (c comparison) holds(a, b int) bool {
	switch c {
	case less:
		return a < b
	case atMost:
		return a <= b
	case greater:
		return a > b
	case atLeast:
		return a >= b
	case equal:
		return a == b
	default:
		return a != b
	}
}

// sum is a number computed from a screen.
type sum interface {
	fmt.Stringer
	value(s *lib.Screen) int
	simplify() sum
}

type number int

func (n number) value(*lib.Screen) int { return int(n) }
func (n number) simplify() sum         { return n }
func (n number) String() string        { return strconv.Itoa(int(n)) }

type numberField int

const (
	floor numberField = iota
	impressions
	openHour
	closeHour
	width
	height
)

var numberFieldNames = []string{"floor", "impressions", "open", "close", "width", "height"}

func (f numberField) value(s *lib.Screen) int {
	switch f {
	case floor:
		return s.FloorCents
	case impressions:
		return s.WeeklyImpressions
	case openHour:
		return s.OpenHour
	case closeHour:
		return s.CloseHour
	case width:
		return s.Width
	default:
		return s.Height
	}
}

func (f numberField) simplify() sum  { return f }
func (f numberField) String() string { return numberFieldNames[f] }

type arithmetic struct {
	op          byte // one of + - *
	left, right sum
}

func calculate(op byte, a, b int) int {
	switch op {
	case '+':
		return a + b
	case '-':
		return a - b
	default:
		return a * b
	}
}

func (a arithmetic) value(s *lib.Screen) int {
	return calculate(a.op, a.left.value(s), a.right.value(s))
}

func (a arithmetic) simplify() sum {
	left, right := a.left.simplify(), a.right.simplify()
	if l, ok := left.(number); ok {
		if r, ok := right.(number); ok {
			return number(calculate(a.op, int(l), int(r)))
		}
	}
	return arithmetic{a.op, left, right}
}

func (a arithmetic) String() string { return fmt.Sprintf("%v %c %v", a.left, a.op, a.right) }

type rule interface {
	fmt.Stringer
	matches(s *lib.Screen) bool
	simplify() rule
}

type constant bool

func (c constant) matches(*lib.Screen) bool { return bool(c) }
func (c constant) simplify() rule           { return c }
func (c constant) String() string           { return strconv.FormatBool(bool(c)) }

type allOf []rule

func (r allOf) matches(s *lib.Screen) bool {
	for _, part := range r {
		if !part.matches(s) {
			return false
		}
	}
	return true
}

func (r allOf) simplify() rule { return simplifyParts(r, true) }

func (r allOf) String() string {
	parts := make([]string, len(r))
	for i, part := range r {
		parts[i] = part.String()
		if _, ok := part.(anyOf); ok {
			parts[i] = "(" + parts[i] + ")"
		}
	}
	return strings.Join(parts, " and ")
}

type anyOf []rule

func (r anyOf) matches(s *lib.Screen) bool {
	for _, part := range r {
		if part.matches(s) {
			return true
		}
	}
	return false
}

func (r anyOf) simplify() rule { return simplifyParts(r, false) }

func (r anyOf) String() string {
	parts := make([]string, len(r))
	for i, part := range r {
		parts[i] = part.String()
	}
	return strings.Join(parts, " or ")
}

// simplifyParts is for an allOf if neutral is true, else for an anyOf.
func simplifyParts(parts []rule, neutral bool) rule {
	var kept []rule
	for _, part := range parts {
		simple := part.simplify()
		all, isAll := simple.(allOf)
		some, isAny := simple.(anyOf)
		value, isConstant := simple.(constant)
		switch {
		case isAll && neutral:
			kept = append(kept, all...)
		case isAny && !neutral:
			kept = append(kept, some...)
		case !isConstant:
			kept = append(kept, simple)
		case bool(value) != neutral:
			return simple
		}
	}
	switch {
	case len(kept) == 0:
		return constant(neutral)
	case len(kept) == 1:
		return kept[0]
	case neutral:
		return allOf(kept)
	default:
		return anyOf(kept)
	}
}

type not struct{ part rule }

func (r not) matches(s *lib.Screen) bool { return !r.part.matches(s) }

func (r not) simplify() rule {
	switch part := r.part.simplify().(type) {
	case constant:
		return !part
	case not:
		return part.part
	case compare:
		return compare{negated[part.op], part.left, part.right}
	default:
		return not{part}
	}
}

func (r not) String() string {
	switch r.part.(type) {
	case allOf, anyOf:
		return fmt.Sprintf("not (%v)", r.part)
	default:
		return fmt.Sprintf("not %v", r.part)
	}
}

type compare struct {
	op          comparison
	left, right sum
}

func (r compare) matches(s *lib.Screen) bool {
	return r.op.holds(r.left.value(s), r.right.value(s))
}

func (r compare) simplify() rule {
	left, right := r.left.simplify(), r.right.simplify()
	a, leftIsNumber := left.(number)
	b, rightIsNumber := right.(number)
	switch {
	case leftIsNumber && rightIsNumber:
		return constant(r.op.holds(int(a), int(b)))
	case leftIsNumber:
		return compare{mirrored[r.op], right, left}
	default:
		return compare{r.op, left, right}
	}
}

func (r compare) String() string { return fmt.Sprintf("%v %v %v", r.left, r.op, r.right) }

type between struct {
	value     sum
	low, high int
}

func (r between) matches(s *lib.Screen) bool {
	value := r.value.value(s)
	return r.low <= value && value <= r.high
}

func (r between) simplify() rule {
	value := r.value.simplify()
	if r.low > r.high {
		return constant(false)
	}
	if n, ok := value.(number); ok {
		return constant(r.low <= int(n) && int(n) <= r.high)
	}
	return between{value, r.low, r.high}
}

func (r between) String() string { return fmt.Sprintf("between(%v, %d, %d)", r.value, r.low, r.high) }

type is struct {
	field textField
	value string
}

func (r is) matches(s *lib.Screen) bool { return r.field.read(s) == r.value }
func (r is) simplify() rule             { return r }
func (r is) String() string             { return fmt.Sprintf(`%v == "%s"`, r.field, r.value) }

type oneOf struct {
	field  textField
	values []string
}

func (r oneOf) matches(s *lib.Screen) bool { return slices.Contains(r.values, r.field.read(s)) }

func (r oneOf) simplify() rule {
	values := slices.Compact(slices.Sorted(slices.Values(r.values)))
	if len(values) == 1 {
		return is{r.field, values[0]}
	}
	return oneOf{r.field, values}
}

func (r oneOf) String() string {
	return fmt.Sprintf(`%v in ("%s")`, r.field, strings.Join(r.values, `", "`))
}

type hasTag string

func (r hasTag) matches(s *lib.Screen) bool { return slices.Contains(s.Tags, string(r)) }
func (r hasTag) simplify() rule             { return r }
func (r hasTag) String() string             { return fmt.Sprintf(`tag has "%s"`, string(r)) }

type blocks int

func (r blocks) matches(s *lib.Screen) bool { return s.BlockedCategories>>r&1 == 1 }
func (r blocks) simplify() rule             { return r }
func (r blocks) String() string             { return fmt.Sprintf("blocks(%d)", int(r)) }

type tokenKind int

const (
	word tokenKind = iota
	symbol
	quoted
	digits
	end
)

type token struct {
	kind  tokenKind
	text  string // of a word, a symbol or a quoted string
	value int    // of digits
	at    int
}

func isLetter(char byte) bool { return 'a' <= char && char <= 'z' }
func isDigit(char byte) bool  { return '0' <= char && char <= '9' }

func lex(text string) ([]token, error) {
	var tokens []token
	at := 0
	for at < len(text) {
		start := at
		char := text[at]
		at++
		switch {
		case char == ' ':
		case isLetter(char):
			for at < len(text) && isLetter(text[at]) {
				at++
			}
			tokens = append(tokens, token{kind: word, text: text[start:at], at: start})
		case isDigit(char):
			value := int(char - '0')
			for ; at < len(text) && isDigit(text[at]); at++ {
				value = value*10 + int(text[at]-'0')
				if value > maxNumber {
					return nil, &ruleError{numberTooLarge, start}
				}
			}
			tokens = append(tokens, token{kind: digits, value: value, at: start})
		case char == '"':
			length := strings.IndexByte(text[at:], '"')
			if length == -1 {
				return nil, &ruleError{unterminatedString, start}
			}
			tokens = append(tokens, token{kind: quoted, text: text[at : at+length], at: start})
			at += length + 1
		case strings.IndexByte("<>=!", char) != -1:
			if at < len(text) && text[at] == '=' {
				at++
			}
			if !slices.Contains(comparisonNames, text[start:at]) {
				return nil, &ruleError{unexpectedCharacter, start}
			}
			tokens = append(tokens, token{kind: symbol, text: text[start:at], at: start})
		case strings.IndexByte("(),+-*", char) != -1:
			tokens = append(tokens, token{kind: symbol, text: text[start:at], at: start})
		default:
			return nil, &ruleError{unexpectedCharacter, start}
		}
	}
	return append(tokens, token{kind: end, at: at}), nil
}

type parser struct {
	tokens   []token
	position int
}

func parse(text string) (rule, error) {
	tokens, err := lex(text)
	if err != nil {
		return nil, err
	}
	p := &parser{tokens: tokens}
	r, err := p.any()
	if err != nil {
		return nil, err
	}
	if p.peek().kind != end {
		return nil, p.unexpected()
	}
	return r, nil
}

func (p *parser) any() (rule, error) {
	parts, err := p.parts("or", p.all)
	if err != nil {
		return nil, err
	}
	if len(parts) == 1 {
		return parts[0], nil
	}
	return anyOf(parts), nil
}

func (p *parser) all() (rule, error) {
	parts, err := p.parts("and", p.unary)
	if err != nil {
		return nil, err
	}
	if len(parts) == 1 {
		return parts[0], nil
	}
	return allOf(parts), nil
}

func (p *parser) parts(separator string, next func() (rule, error)) ([]rule, error) {
	first, err := next()
	if err != nil {
		return nil, err
	}
	parts := []rule{first}
	for p.accept(separator) {
		part, err := next()
		if err != nil {
			return nil, err
		}
		parts = append(parts, part)
	}
	return parts, nil
}

func (p *parser) unary() (rule, error) {
	if !p.accept("not") {
		return p.test()
	}
	part, err := p.unary()
	if err != nil {
		return nil, err
	}
	return not{part}, nil
}

func (p *parser) test() (rule, error) {
	switch {
	case p.accept("("):
		r, err := p.any()
		if err != nil {
			return nil, err
		}
		return r, p.expect(")")
	case p.accept("true"):
		return constant(true), nil
	case p.accept("false"):
		return constant(false), nil
	case p.accept("between"):
		return p.between()
	case p.accept("blocks"):
		return p.blocks()
	case p.accept("tag"):
		if err := p.expect("has"); err != nil {
			return nil, err
		}
		tag, err := p.string()
		return hasTag(tag), err
	}
	if t := p.peek(); t.kind == word {
		if field := slices.Index(textFieldNames, t.text); field != -1 {
			p.position++
			return p.textTest(textField(field))
		}
	}
	left, err := p.sum()
	if err != nil {
		return nil, err
	}
	op, err := p.comparison()
	if err != nil {
		return nil, err
	}
	right, err := p.sum()
	return compare{op, left, right}, err
}

func (p *parser) between() (rule, error) {
	if err := p.expect("("); err != nil {
		return nil, err
	}
	value, err := p.sum()
	if err != nil {
		return nil, err
	}
	if err := p.expect(","); err != nil {
		return nil, err
	}
	low, err := p.number()
	if err != nil {
		return nil, err
	}
	if err := p.expect(","); err != nil {
		return nil, err
	}
	high, err := p.number()
	if err != nil {
		return nil, err
	}
	return between{value, low, high}, p.expect(")")
}

func (p *parser) blocks() (rule, error) {
	if err := p.expect("("); err != nil {
		return nil, err
	}
	at := p.peek().at
	category, err := p.number()
	if err != nil {
		return nil, err
	}
	if category < 0 || category >= lib.CategoryCount {
		return nil, &ruleError{unknownCategory, at}
	}
	return blocks(category), p.expect(")")
}

func (p *parser) textTest(field textField) (rule, error) {
	if p.accept("==") {
		value, err := p.string()
		return is{field, value}, err
	}
	if p.accept("!=") {
		value, err := p.string()
		return not{is{field, value}}, err
	}
	if t := p.peek(); t.kind == symbol && slices.Contains(comparisonNames, t.text) {
		return nil, &ruleError{typeMismatch, t.at}
	}
	isNegated := p.accept("not")
	if err := p.expect("in"); err != nil {
		return nil, err
	}
	if err := p.expect("("); err != nil {
		return nil, err
	}
	var values []string
	for {
		value, err := p.string()
		if err != nil {
			return nil, err
		}
		values = append(values, value)
		if !p.accept(",") {
			break
		}
	}
	if err := p.expect(")"); err != nil {
		return nil, err
	}
	if isNegated {
		return not{oneOf{field, values}}, nil
	}
	return oneOf{field, values}, nil
}

func (p *parser) sum() (sum, error) {
	left, err := p.product()
	if err != nil {
		return nil, err
	}
	for {
		var op byte
		switch {
		case p.accept("+"):
			op = '+'
		case p.accept("-"):
			op = '-'
		default:
			return left, nil
		}
		right, err := p.product()
		if err != nil {
			return nil, err
		}
		left = arithmetic{op, left, right}
	}
}

func (p *parser) product() (sum, error) {
	left, err := p.factor()
	if err != nil {
		return nil, err
	}
	for p.accept("*") {
		right, err := p.factor()
		if err != nil {
			return nil, err
		}
		left = arithmetic{'*', left, right}
	}
	return left, nil
}

func (p *parser) factor() (sum, error) {
	t := p.peek()
	if t.kind != word {
		value, err := p.number()
		return number(value), err
	}
	if slices.Contains(textFieldNames, t.text) {
		return nil, &ruleError{typeMismatch, t.at}
	}
	field := slices.Index(numberFieldNames, t.text)
	if field == -1 {
		return nil, &ruleError{unknownField, t.at}
	}
	p.position++
	return numberField(field), nil
}

func (p *parser) comparison() (comparison, error) {
	t := p.peek()
	op := slices.Index(comparisonNames, t.text)
	if t.kind != symbol || op == -1 {
		return 0, p.unexpected()
	}
	p.position++
	return comparison(op), nil
}

func (p *parser) number() (int, error) {
	sign := 1
	if p.accept("-") {
		sign = -1
	}
	t := p.peek()
	if t.kind == quoted {
		return 0, &ruleError{typeMismatch, t.at}
	}
	if t.kind != digits {
		return 0, p.unexpected()
	}
	p.position++
	return sign * t.value, nil
}

func (p *parser) string() (string, error) {
	t := p.peek()
	if t.kind == digits {
		return "", &ruleError{typeMismatch, t.at}
	}
	if t.kind != quoted {
		return "", p.unexpected()
	}
	p.position++
	return t.text, nil
}

func (p *parser) peek() token { return p.tokens[p.position] }

// accept moves past the word or symbol if it is next.
func (p *parser) accept(text string) bool {
	t := p.peek()
	isNext := (t.kind == word || t.kind == symbol) && t.text == text
	if isNext {
		p.position++
	}
	return isNext
}

func (p *parser) expect(text string) error {
	if !p.accept(text) {
		return p.unexpected()
	}
	return nil
}

func (p *parser) unexpected() error { return &ruleError{unexpectedToken, p.peek().at} }

func drawList(rng *lib.Rng, from []string) string {
	items := make([]string, 1+rng.Below(5))
	for k := range items {
		items[k] = `"` + from[rng.Below(len(from))] + `"`
	}
	return strings.Join(items, ", ")
}

func drawTest(rng *lib.Rng) string {
	op := comparisonNames[rng.Below(6)]
	switch rng.Below(12) {
	case 0:
		return fmt.Sprintf("country in (%s)", drawList(rng, lib.Countries))
	case 1:
		return fmt.Sprintf("country not in (%s)", drawList(rng, lib.Countries))
	case 2:
		return fmt.Sprintf("venue in (%s)", drawList(rng, lib.Venues))
	case 3:
		return fmt.Sprintf(`venue %s "%s"`, []string{"==", "!="}[rng.Below(2)], lib.Venues[rng.Below(16)])
	case 4:
		return fmt.Sprintf(`tag has "%s"`, lib.Tags[rng.Below(32)])
	case 5:
		return fmt.Sprintf("floor %s %d", op, 50+rng.Below(1950))
	case 6:
		return fmt.Sprintf("%d %s impressions", rng.Below(200_000), op)
	case 7:
		low := rng.Below(9)
		return fmt.Sprintf("between(open, %d, %d)", low, low-1+rng.Below(6))
	case 8:
		return fmt.Sprintf("blocks(%d)", rng.Below(24))
	case 9:
		return fmt.Sprintf("width * height %s %d * 1000000", op, 1+rng.Below(8))
	case 10:
		return fmt.Sprintf("close - open %s %d + %d", op, 10+rng.Below(8), rng.Below(5))
	default:
		if rng.Below(2) == 0 {
			return "true"
		}
		return fmt.Sprintf("%d * 2 %s %d - %d", rng.Below(9), op, rng.Below(9), rng.Below(9))
	}
}

// drawRule leaves half of the parts without brackets, so that their grouping is up to precedence.
func drawRule(rng *lib.Rng, depth int) string {
	if depth == 0 || rng.Below(5) == 0 {
		return drawTest(rng)
	}
	drawPart := func() string {
		part := drawRule(rng, depth-1)
		if rng.Below(2) == 0 {
			return "(" + part + ")"
		}
		return part
	}
	kind := rng.Below(5)
	if kind == 0 {
		return "not " + drawPart()
	}
	parts := make([]string, 2+rng.Below(3))
	for k := range parts {
		parts[k] = drawPart()
	}
	if kind <= 2 {
		return strings.Join(parts, " and ")
	}
	return strings.Join(parts, " or ")
}

var invalidTests = []string{`floor == "GB"`, "country < 5", "venue == 5", "country * 2 > 5", "blocks(24)", "floor < 1000000001"}

func damage(rng *lib.Rng, text string) string {
	kind := rng.Below(3)
	at := rng.Below(len(text))
	switch kind {
	case 0:
		return text[:at]
	case 1:
		return text[:at] + string(`"(),<$&x9`[rng.Below(9)]) + text[at:]
	default:
		return text + " and " + invalidTests[rng.Below(len(invalidTests))]
	}
}

func main() {
	pool := lib.MakePool(6_000, 6)

	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range ruleCount {
			text := drawRule(rng, 3)
			if rng.Below(8) == 0 {
				text = damage(rng, text)
			}
			parsed, err := parse(text)
			if invalid, ok := errors.AsType[*ruleError](err); ok {
				hash.AddInt(int(invalid.kind))
				hash.AddInt(invalid.at)
				continue
			}
			r := parsed.simplify()
			count, idSum := 0, 0
			for s := range pool {
				if r.matches(&pool[s]) {
					count++
					idSum += pool[s].ID
				}
			}
			hash.AddString(r.String())
			hash.AddInt(count)
			hash.AddInt(idSum)
		}
		return hash.Value()
	})
}
