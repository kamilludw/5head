package main

import (
	"errors"
	"fmt"
	"log"
	"math"
	"slices"
	"unicode/utf8"

	lib "fivehead/lib/go"
)

const (
	requestCount = 2048
	perIteration = 16_000
	nowUs        = 1_798_000_000_000_000
)

var places = []string{"", "Main hall", "Café am Bahnhof", "Østre gate", "駅前 2番", "Rooftop 🌇 west"}

type request struct {
	id                string
	receivedUs        int
	test              bool
	screen            screen
	spots             []spot
	blockedCategories []int
	blockedDomains    []string
}

type screen struct {
	code, place        string
	latMicro, lonMicro int
	width, height      int
	token              []byte
}

type spot struct {
	id          int
	floor       float64
	impressions float64
	durationsMs []int
	deals       []deal
}

type deal struct {
	id            string
	price         float64
	balanceMicros int
}

// trace is what the reader does not know yet.
type trace struct {
	session int
	shard   uint32
	origin  string
}

const (
	wireVarint  = 0
	wireFixed64 = 1
	wireBytes   = 2
	wireFixed32 = 5

	maxVarintSize = 8
	maxInt        = 1<<53 - 1
)

// --- Writing

type writer struct{ bytes []byte }

func (w *writer) int(field, n int) {
	if n == 0 {
		return
	}
	w.varint(field<<3 | wireVarint)
	w.varint(n)
}

func (w *writer) signed(field, n int) {
	if n < 0 {
		w.int(field, -2*n-1)
	} else {
		w.int(field, 2*n)
	}
}

func (w *writer) bool(field int, value bool) {
	if value {
		w.int(field, 1)
	}
}

func (w *writer) double(field int, x float64) {
	if x == 0 {
		return
	}
	w.varint(field<<3 | wireFixed64)
	bits := math.Float64bits(x)
	for shift := 0; shift < 64; shift += 8 {
		w.bytes = append(w.bytes, byte(bits>>shift))
	}
}

func (w *writer) fixed32(field int, n uint32) {
	if n == 0 {
		return
	}
	w.varint(field<<3 | wireFixed32)
	for shift := 0; shift < 32; shift += 8 {
		w.bytes = append(w.bytes, byte(n>>shift))
	}
}

func (w *writer) text(field int, text string) {
	if text != "" {
		w.textElement(field, text)
	}
}

// textElement writes the text even if it is empty.
func (w *writer) textElement(field int, text string) {
	start := w.open(field)
	w.bytes = append(w.bytes, text...)
	w.close(start)
}

func (w *writer) blob(field int, bytes []byte) {
	if len(bytes) == 0 {
		return
	}
	start := w.open(field)
	w.bytes = append(w.bytes, bytes...)
	w.close(start)
}

func (w *writer) packed(field int, numbers []int) {
	if len(numbers) == 0 {
		return
	}
	start := w.open(field)
	for _, n := range numbers {
		w.varint(n)
	}
	w.close(start)
}

// open starts something nested; it returns where its content starts, for close.
func (w *writer) open(field int) int {
	w.varint(field<<3 | wireBytes)
	w.bytes = append(w.bytes, 0)
	return len(w.bytes)
}

func (w *writer) close(start int) {
	end := len(w.bytes)
	length := end - start
	extra := 0
	for rest := length; rest > 127; rest >>= 7 {
		w.bytes = append(w.bytes, 0)
		extra++
	}
	if extra > 0 {
		copy(w.bytes[start+extra:], w.bytes[start:end])
	}
	at := start - 1
	for ; length > 127; length >>= 7 {
		w.bytes[at] = byte(length) | 128
		at++
	}
	w.bytes[at] = byte(length)
}

func (w *writer) varint(n int) {
	for ; n > 127; n >>= 7 {
		w.bytes = append(w.bytes, byte(n)|128)
	}
	w.bytes = append(w.bytes, byte(n))
}

func (s *screen) write(w *writer) {
	w.text(1, s.code)
	w.text(2, s.place)
	w.signed(3, s.latMicro)
	w.signed(4, s.lonMicro)
	w.int(5, s.width)
	w.int(6, s.height)
	w.blob(7, s.token)
}

func (d *deal) write(w *writer) {
	w.text(1, d.id)
	w.double(2, d.price)
	w.signed(3, d.balanceMicros)
}

func (s *spot) write(w *writer) {
	w.int(1, s.id)
	w.double(2, s.floor)
	w.double(3, s.impressions)
	w.packed(4, s.durationsMs)
	for i := range s.deals {
		start := w.open(5)
		s.deals[i].write(w)
		w.close(start)
	}
}

func encode(q *request, t *trace) []byte {
	w := &writer{make([]byte, 0, 512)}
	w.text(1, q.id)
	w.int(2, q.receivedUs)
	w.bool(3, q.test)
	start := w.open(4)
	q.screen.write(w)
	w.close(start)
	for i := range q.spots {
		start := w.open(5)
		q.spots[i].write(w)
		w.close(start)
	}
	w.packed(6, q.blockedCategories)
	for _, domain := range q.blockedDomains {
		w.textElement(7, domain)
	}
	w.int(16, t.session)
	w.fixed32(17, t.shard)
	w.text(18, t.origin)
	return w.bytes
}

// --- Reading

var (
	errTruncated = errors.New("a value reaches past the end")
	errVarint    = errors.New("a varint is too large")
	errTag       = errors.New("a tag is not valid")
	errText      = errors.New("a text is not valid UTF-8")
	errDouble    = errors.New("a double is not finite")

	// The fault numbers of the SPEC, from 1.
	faults = []error{errTruncated, errVarint, errTag, errText, errDouble}
)

type reader struct{ bytes []byte }

func (r *reader) hasMore() bool { return len(r.bytes) > 0 }

func (r *reader) tag() (int, error) {
	tag, err := r.varint()
	if err == nil && tag < 8 {
		err = errTag
	}
	return tag, err
}

func (r *reader) varint() (int, error) {
	value := 0
	for n := range maxVarintSize {
		b, err := r.take(1)
		if err != nil {
			return 0, err
		}
		value |= int(b[0]&127) << (7 * n)
		if b[0] < 128 {
			if value > maxInt {
				break
			}
			return value, nil
		}
	}
	return 0, errVarint
}

func (r *reader) signed() (int, error) {
	n, err := r.varint()
	return n>>1 ^ -(n & 1), err
}

func (r *reader) bool() (bool, error) {
	n, err := r.varint()
	return n != 0, err
}

func (r *reader) double() (float64, error) {
	bytes, err := r.take(8)
	if err != nil {
		return 0, err
	}
	bits := uint64(0)
	for n, b := range bytes {
		bits |= uint64(b) << (8 * n)
	}
	x := math.Float64frombits(bits)
	if math.IsNaN(x) || math.IsInf(x, 0) {
		return 0, errDouble
	}
	return x, nil
}

func (r *reader) nested() (*reader, error) {
	length, err := r.varint()
	if err != nil {
		return nil, err
	}
	bytes, err := r.take(length)
	return &reader{bytes}, err
}

func (r *reader) blob() ([]byte, error) {
	content, err := r.nested()
	if err != nil {
		return nil, err
	}
	return slices.Clone(content.bytes), nil
}

func (r *reader) text() (string, error) {
	content, err := r.nested()
	if err != nil {
		return "", err
	}
	if !utf8.Valid(content.bytes) {
		return "", errText
	}
	return string(content.bytes), nil
}

// packed appends a packed list.
func (r *reader) packed(numbers []int) ([]int, error) {
	list, err := r.nested()
	if err != nil {
		return nil, err
	}
	for list.hasMore() {
		n, err := list.varint()
		if err != nil {
			return nil, err
		}
		numbers = append(numbers, n)
	}
	return numbers, nil
}

func (r *reader) skip(tag int) error {
	var err error
	switch tag & 7 {
	case wireVarint:
		_, err = r.varint()
	case wireFixed64:
		_, err = r.take(8)
	case wireBytes:
		_, err = r.nested()
	case wireFixed32:
		_, err = r.take(4)
	default:
		err = errTag
	}
	return err
}

func (r *reader) take(size int) ([]byte, error) {
	if size > len(r.bytes) {
		return nil, errTruncated
	}
	taken := r.bytes[:size]
	r.bytes = r.bytes[size:]
	return taken, nil
}

func readScreen(r *reader) (screen, error) {
	var s screen
	for r.hasMore() {
		tag, err := r.tag()
		if err != nil {
			return s, err
		}
		switch tag {
		case 1<<3 | wireBytes:
			s.code, err = r.text()
		case 2<<3 | wireBytes:
			s.place, err = r.text()
		case 3<<3 | wireVarint:
			s.latMicro, err = r.signed()
		case 4<<3 | wireVarint:
			s.lonMicro, err = r.signed()
		case 5<<3 | wireVarint:
			s.width, err = r.varint()
		case 6<<3 | wireVarint:
			s.height, err = r.varint()
		case 7<<3 | wireBytes:
			s.token, err = r.blob()
		default:
			err = r.skip(tag)
		}
		if err != nil {
			return s, err
		}
	}
	return s, nil
}

func readDeal(r *reader) (deal, error) {
	var d deal
	for r.hasMore() {
		tag, err := r.tag()
		if err != nil {
			return d, err
		}
		switch tag {
		case 1<<3 | wireBytes:
			d.id, err = r.text()
		case 2<<3 | wireFixed64:
			d.price, err = r.double()
		case 3<<3 | wireVarint:
			d.balanceMicros, err = r.signed()
		default:
			err = r.skip(tag)
		}
		if err != nil {
			return d, err
		}
	}
	return d, nil
}

func readSpot(r *reader) (spot, error) {
	var s spot
	for r.hasMore() {
		tag, err := r.tag()
		if err != nil {
			return s, err
		}
		switch tag {
		case 1<<3 | wireVarint:
			s.id, err = r.varint()
		case 2<<3 | wireFixed64:
			s.floor, err = r.double()
		case 3<<3 | wireFixed64:
			s.impressions, err = r.double()
		case 4<<3 | wireBytes:
			s.durationsMs, err = r.packed(s.durationsMs)
		case 5<<3 | wireBytes:
			var d deal
			d, err = readNested(r, readDeal)
			s.deals = append(s.deals, d)
		default:
			err = r.skip(tag)
		}
		if err != nil {
			return s, err
		}
	}
	return s, nil
}

func readNested[T any](r *reader, read func(*reader) (T, error)) (T, error) {
	content, err := r.nested()
	if err != nil {
		var none T
		return none, err
	}
	return read(content)
}

func decode(bytes []byte) (*request, error) {
	r := &reader{bytes}
	var q request
	for r.hasMore() {
		tag, err := r.tag()
		if err != nil {
			return nil, err
		}
		switch tag {
		case 1<<3 | wireBytes:
			q.id, err = r.text()
		case 2<<3 | wireVarint:
			q.receivedUs, err = r.varint()
		case 3<<3 | wireVarint:
			q.test, err = r.bool()
		case 4<<3 | wireBytes:
			q.screen, err = readNested(r, readScreen)
		case 5<<3 | wireBytes:
			var s spot
			s, err = readNested(r, readSpot)
			q.spots = append(q.spots, s)
		case 6<<3 | wireBytes:
			q.blockedCategories, err = r.packed(q.blockedCategories)
		case 7<<3 | wireBytes:
			var domain string
			domain, err = r.text()
			q.blockedDomains = append(q.blockedDomains, domain)
		default:
			err = r.skip(tag)
		}
		if err != nil {
			return nil, err
		}
	}
	return &q, nil
}

// --- The requests

func makeSpot(rng *lib.Rng, id int) spot {
	s := spot{id: id, floor: float64(rng.Below(2000)) / 100, impressions: 1 + float64(rng.Float()*40)}
	s.durationsMs = make([]int, 1+rng.Below(4))
	for n := range s.durationsMs {
		s.durationsMs[n] = 1000 * (5 + rng.Below(26))
	}
	s.deals = make([]deal, rng.Below(4))
	for n := range s.deals {
		s.deals[n] = deal{
			id:            fmt.Sprintf("deal-%d", rng.Below(100_000)),
			price:         float64(rng.Below(5000)) / 100,
			balanceMicros: int(math.Floor((rng.Float() - 0.5) * (1 << 50))),
		}
	}
	return s
}

func makeRequest(rng *lib.Rng, s *lib.Screen) request {
	q := request{id: fmt.Sprintf("%08x-%08x", rng.Next(), rng.Next()), test: rng.Below(10) == 0}
	q.screen = screen{
		code:     s.Code,
		place:    places[rng.Below(len(places))],
		latMicro: int(math.Floor(s.Lat * 1_000_000)),
		lonMicro: int(math.Floor(s.Lon * 1_000_000)),
		width:    s.Width,
		height:   s.Height,
		token:    make([]byte, 16),
	}
	for n := range q.screen.token {
		q.screen.token[n] = byte(rng.Below(256))
	}
	q.spots = make([]spot, 1+rng.Below(3))
	for n := range q.spots {
		q.spots[n] = makeSpot(rng, n+1)
	}
	q.blockedCategories = make([]int, rng.Below(20))
	for n := range q.blockedCategories {
		q.blockedCategories[n] = rng.Below(1000)
	}
	q.blockedDomains = make([]string, rng.Below(6))
	for n := range q.blockedDomains {
		q.blockedDomains[n] = fmt.Sprintf("brand%d.example", rng.Below(500))
	}
	return q
}

func makeTrace(rng *lib.Rng) trace {
	return trace{
		session: int(math.Floor(rng.Float() * (1 << 52))),
		shard:   uint32(rng.Below(64)),
		origin:  fmt.Sprintf("edge-%d", rng.Below(40)),
	}
}

func hashRequest(hash *lib.Hash, q *request, withText bool) {
	hash.AddFloat(float64(q.receivedUs))
	if q.test {
		hash.Add(1)
	} else {
		hash.Add(0)
	}
	for _, n := range []int{q.screen.latMicro, q.screen.lonMicro, q.screen.width, q.screen.height, len(q.spots)} {
		hash.AddInt(n)
	}
	for _, s := range q.spots {
		hash.AddInt(s.id)
		hash.AddFloat(s.floor)
		hash.AddFloat(s.impressions)
		hash.AddInt(len(s.durationsMs))
		for _, duration := range s.durationsMs {
			hash.AddInt(duration)
		}
		hash.AddInt(len(s.deals))
		for _, d := range s.deals {
			hash.AddFloat(d.price)
			hash.AddFloat(float64(d.balanceMicros))
			if withText {
				hash.AddString(d.id)
			}
		}
	}
	hash.AddInt(len(q.blockedCategories))
	for _, category := range q.blockedCategories {
		hash.AddInt(category)
	}
	hash.AddInt(len(q.blockedDomains))
	if withText {
		for _, text := range append([]string{q.id, q.screen.code, q.screen.place}, q.blockedDomains...) {
			hash.AddString(text)
		}
		hash.AddBytes(q.screen.token)
	}
}

func main() {
	type input struct {
		request request
		trace   trace
	}
	setup := lib.NewRng(1)
	inputs := make([]input, requestCount)
	for n, s := range lib.MakePool(requestCount, 1) {
		inputs[n] = input{makeRequest(setup, &s), makeTrace(setup)}
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		start := rng.Below(requestCount)
		hash := lib.NewHash()
		for k := range perIteration {
			in := &inputs[(start+k)%requestCount]
			in.request.receivedUs = nowUs + 60_000_000*i + 1000*k
			bytes := encode(&in.request, &in.trace)
			hash.AddInt(len(bytes))
			if k%32 == 31 {
				at := rng.Below(len(bytes))
				bytes[at] = byte(rng.Below(256))
			}
			decoded, err := decode(bytes)
			if err != nil {
				fault := slices.Index(faults, err)
				if fault < 0 {
					log.Fatal(err)
				}
				hash.AddInt(fault + 1)
				continue
			}
			hash.Add(0)
			hashRequest(hash, decoded, i%8 == 7)
		}
		return hash.Value()
	})
}
