package main

import (
	"fmt"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

type fault int

const (
	faultUnterminated fault = iota
	faultMismatch
	faultEntity
	faultSyntax
	faultValue
)

type xmlError struct {
	fault fault
	at    int
}

func (e *xmlError) Error() string { return fmt.Sprintf("fault %d at %d", e.fault, e.at) }

// --- Reading

type attribute struct{ name, value string }

type tag struct {
	name       string
	attributes []attribute
}

type tokenKind int

const (
	startToken tokenKind = iota
	endToken
	textToken
	eofToken
)

type token struct {
	kind tokenKind
	tag  *tag   // of a start
	text string // of a text
}

func isNameChar(char byte) bool {
	isLetter := char >= 'a' && char <= 'z' || char >= 'A' && char <= 'Z'
	return isLetter || char >= '0' && char <= '9' || char == '-' || char == '.' || char == ':' || char == '_'
}

func isSpace(char byte) bool {
	return char == ' ' || char == '\n' || char == '\t' || char == '\r'
}

// characterOf returns what an entity, the part between & and ;, stands for.
func characterOf(entity string) (string, bool) {
	switch entity {
	case "amp":
		return "&", true
	case "lt":
		return "<", true
	case "gt":
		return ">", true
	case "quot":
		return `"`, true
	case "apos":
		return "'", true
	}
	digits, ok := strings.CutPrefix(entity, "#")
	if !ok {
		return "", false
	}
	base := 10
	if hex, ok := strings.CutPrefix(digits, "x"); ok {
		digits, base = hex, 16
	}
	code, err := strconv.ParseUint(digits, base, 32)
	if err != nil || code == 0 || code > utf8.MaxRune {
		return "", false
	}
	return string(rune(code)), true
}

// xmlReader is a pull parser.
type xmlReader struct {
	text       string
	pos        int
	open       []string // the names of the open elements
	selfClosed bool     // the last tag closed itself: its end is still to come
}

func (r *xmlReader) fail(f fault) error { return &xmlError{f, r.pos} }

// nextChild returns the next child of the open element, which the caller must read to its end; nil at the end of
// the open one.
func (r *xmlReader) nextChild() (*tag, error) {
	for {
		t, err := r.next()
		if err != nil {
			return nil, err
		}
		if t.kind != textToken {
			return t.tag, nil
		}
	}
}

// readText returns the text of the open element, up to its end.
func (r *xmlReader) readText() (string, error) {
	text := ""
	for {
		t, err := r.next()
		if err != nil {
			return "", err
		}
		switch t.kind {
		case textToken:
			text += t.text
		case startToken:
			if err := r.skip(); err != nil {
				return "", err
			}
		default:
			return strings.TrimSpace(text), nil
		}
	}
}

// skip passes over the rest of the open element.
func (r *xmlReader) skip() error {
	for {
		child, err := r.nextChild()
		if child == nil || err != nil {
			return err
		}
		if err := r.skip(); err != nil {
			return err
		}
	}
}

func (r *xmlReader) attribute(t *tag, name string) (string, error) {
	i := slices.IndexFunc(t.attributes, func(a attribute) bool { return a.name == name })
	if i < 0 {
		return "", r.fail(faultValue)
	}
	return t.attributes[i].value, nil
}

func (r *xmlReader) next() (token, error) {
	if r.selfClosed {
		r.selfClosed = false
		r.open = r.open[:len(r.open)-1]
		return token{kind: endToken}, nil
	}
	for r.pos < len(r.text) {
		if r.text[r.pos] != '<' {
			text, err := r.readCharacters()
			return token{kind: textToken, text: text}, err
		}
		if _, ok, err := r.enclosed("<!--", "-->"); err != nil {
			return token{}, err
		} else if ok {
			continue
		}
		if _, ok, err := r.enclosed("<?", "?>"); err != nil {
			return token{}, err
		} else if ok {
			continue
		}
		if cdata, ok, err := r.enclosed("<![CDATA[", "]]>"); err != nil || ok {
			return token{kind: textToken, text: cdata}, err
		}
		closed, ok, err := r.enclosed("</", ">")
		if err != nil {
			return token{}, err
		}
		if !ok {
			t, err := r.readTag()
			return token{kind: startToken, tag: t}, err
		}
		last := len(r.open) - 1
		if last < 0 || r.open[last] != strings.TrimRight(closed, " \n\t\r") {
			return token{}, r.fail(faultMismatch)
		}
		r.open = r.open[:last]
		return token{kind: endToken}, nil
	}
	if len(r.open) > 0 {
		return token{}, r.fail(faultUnterminated)
	}
	return token{kind: eofToken}, nil
}

func (r *xmlReader) readCharacters() (string, error) {
	raw := r.text[r.pos:]
	if end := strings.IndexByte(raw, '<'); end >= 0 {
		raw = raw[:end]
	}
	r.pos += len(raw)
	return r.unescape(raw)
}

func (r *xmlReader) readTag() (*tag, error) {
	r.pos++
	name, err := r.readName()
	if err != nil {
		return nil, err
	}
	t := &tag{name: name}
	for {
		for r.pos < len(r.text) && isSpace(r.text[r.pos]) {
			r.pos++
		}
		if r.accept(">") {
			break
		}
		if r.accept("/>") {
			r.selfClosed = true
			break
		}
		a, err := r.readAttribute()
		if err != nil {
			return nil, err
		}
		t.attributes = append(t.attributes, a)
	}
	r.open = append(r.open, name)
	return t, nil
}

func (r *xmlReader) readAttribute() (attribute, error) {
	name, err := r.readName()
	if err != nil {
		return attribute{}, err
	}
	if !r.accept("=") {
		return attribute{}, r.fail(faultSyntax)
	}
	raw, ok, err := r.enclosed(`"`, `"`)
	if !ok && err == nil {
		raw, ok, err = r.enclosed("'", "'")
	}
	if err != nil {
		return attribute{}, err
	}
	if !ok {
		return attribute{}, r.fail(faultSyntax)
	}
	value, err := r.unescape(raw)
	return attribute{name, value}, err
}

func (r *xmlReader) readName() (string, error) {
	from := r.pos
	for r.pos < len(r.text) && isNameChar(r.text[r.pos]) {
		r.pos++
	}
	if r.pos == from {
		return "", r.fail(faultSyntax)
	}
	return r.text[from:r.pos], nil
}

func (r *xmlReader) accept(mark string) bool {
	if !strings.HasPrefix(r.text[r.pos:], mark) {
		return false
	}
	r.pos += len(mark)
	return true
}

// enclosed moves past the closing mark, if the opening one is next, and returns what is between them.
func (r *xmlReader) enclosed(opening, closing string) (string, bool, error) {
	if !r.accept(opening) {
		return "", false, nil
	}
	inner, _, found := strings.Cut(r.text[r.pos:], closing)
	if !found {
		return "", false, r.fail(faultUnterminated)
	}
	r.pos += len(inner) + len(closing)
	return inner, true, nil
}

func (r *xmlReader) unescape(raw string) (string, error) {
	at := strings.IndexByte(raw, '&')
	if at < 0 {
		return raw, nil
	}
	var text strings.Builder
	for at >= 0 {
		text.WriteString(raw[:at])
		entity, rest, found := strings.Cut(raw[at+1:], ";")
		char, ok := characterOf(entity)
		if !found || !ok {
			return "", r.fail(faultEntity)
		}
		text.WriteString(char)
		raw = rest
		at = strings.IndexByte(raw, '&')
	}
	text.WriteString(raw)
	return text.String(), nil
}

// --- Writing

type style struct {
	cdata      bool // write URLs as CDATA
	references bool // write characters beyond ASCII as references
}

func escapeOf(char rune, references bool) (string, bool) {
	switch char {
	case '&':
		return "&amp;", true
	case '<':
		return "&lt;", true
	case '>':
		return "&gt;", true
	case '"':
		return "&quot;", true
	case '\'':
		return "&apos;", true
	}
	if !references || char < 128 {
		return "", false
	}
	if char < 256 {
		return fmt.Sprintf("&#%d;", char), true
	}
	return fmt.Sprintf("&#x%X;", char), true
}

type xmlWriter struct {
	text  strings.Builder
	style style
	open  []string
}

func newXMLWriter(s style) *xmlWriter {
	w := &xmlWriter{style: s}
	w.text.WriteString(`<?xml version="1.0" encoding="UTF-8"?>` + "\n")
	return w
}

func (w *xmlWriter) start(name string, attributes ...attribute) {
	w.writeTag(name, attributes)
	w.text.WriteByte('\n')
	w.open = append(w.open, name)
}

func (w *xmlWriter) end() {
	last := len(w.open) - 1
	name := w.open[last]
	w.open = w.open[:last]
	w.indent()
	w.writeEnd(name)
}

func (w *xmlWriter) element(name, text string, attributes ...attribute) {
	w.writeTag(name, attributes)
	w.escape(text)
	w.writeEnd(name)
}

func (w *xmlWriter) url(name, url string, attributes ...attribute) {
	if !w.style.cdata {
		w.element(name, url, attributes...)
		return
	}
	w.writeTag(name, attributes)
	w.text.WriteString("<![CDATA[")
	w.text.WriteString(url)
	w.text.WriteString("]]>")
	w.writeEnd(name)
}

// raw writes a line of markup as it stands.
func (w *xmlWriter) raw(markup string) {
	w.indent()
	w.text.WriteString(markup)
	w.text.WriteByte('\n')
}

func (w *xmlWriter) indent() {
	for range w.open {
		w.text.WriteString("  ")
	}
}

func (w *xmlWriter) writeTag(name string, attributes []attribute) {
	w.indent()
	w.text.WriteByte('<')
	w.text.WriteString(name)
	for _, a := range attributes {
		w.text.WriteByte(' ')
		w.text.WriteString(a.name)
		w.text.WriteString(`="`)
		w.escape(a.value)
		w.text.WriteByte('"')
	}
	w.text.WriteByte('>')
}

func (w *xmlWriter) writeEnd(name string) {
	w.text.WriteString("</")
	w.text.WriteString(name)
	w.text.WriteString(">\n")
}

// escape copies the runs between the characters it replaces.
func (w *xmlWriter) escape(text string) {
	from := 0
	for i, char := range text {
		replacement, ok := escapeOf(char, w.style.references)
		if !ok {
			continue
		}
		w.text.WriteString(text[from:i])
		w.text.WriteString(replacement)
		from = i + utf8.RuneLen(char)
	}
	w.text.WriteString(text[from:])
}
