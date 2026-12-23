package main

import (
	"fmt"
	"strconv"
	"strings"
)

type tracking struct{ event, url string }

type media struct {
	kind          string
	streaming     bool
	width, height int
	bitrate       int
	url           string
}

// linear is what a creative holds; a wrapper's has trackings only.
type linear struct {
	seconds      int
	clickThrough string
	trackings    []tracking
	media        []media
}

// body is a *wrapper or an *inline.
type body interface{ isBody() }

type wrapper struct {
	next      string
	mayFollow bool
}

type inline struct {
	title, advertiser string
	priceCents        int
}

func (*wrapper) isBody() {}
func (*inline) isBody()  {}

type ad struct {
	id, system          string
	errors, impressions []string
	linear              linear
	body                body
}

// --- Writing

// writeDocument writes an empty response if there is no ad.
func writeDocument(a *ad, s style) string {
	xml := newXMLWriter(s)
	xml.start("VAST", attribute{"version", "4.2"})
	if a != nil {
		a.write(xml)
	}
	xml.end()
	return xml.text.String()
}

func (a *ad) write(xml *xmlWriter) {
	xml.raw(`<!-- <Ad> "` + a.id + `" -->`)
	xml.start("Ad", attribute{"id", a.id})
	if w, ok := a.body.(*wrapper); ok {
		xml.start("Wrapper", attribute{"followAdditionalWrappers", strconv.FormatBool(w.mayFollow)})
	} else {
		xml.start("InLine")
	}
	xml.element("AdSystem", a.system)
	for _, url := range a.errors {
		xml.url("Error", url)
	}
	for _, url := range a.impressions {
		xml.url("Impression", url)
	}
	switch b := a.body.(type) {
	case *wrapper:
		xml.url("VASTAdTagURI", b.next)
		a.linear.write(xml, false)
	case *inline:
		xml.element("AdTitle", b.title)
		xml.element("Advertiser", b.advertiser)
		xml.element("Pricing", fmt.Sprintf("%d.%02d", b.priceCents/100, b.priceCents%100), attribute{"model", "CPM"})
		a.linear.write(xml, true)
		writeExtensions(xml)
	}
	xml.end()
	xml.end()
}

func (l *linear) write(xml *xmlWriter, isInline bool) {
	for _, name := range []string{"Creatives", "Creative", "Linear"} {
		xml.start(name)
	}
	if isInline {
		xml.element("Duration", fmt.Sprintf("%02d:%02d:%02d", l.seconds/3600, l.seconds/60%60, l.seconds%60))
	}
	xml.start("TrackingEvents")
	for _, t := range l.trackings {
		xml.url("Tracking", t.url, attribute{"event", t.event})
	}
	xml.end()
	if isInline {
		xml.start("VideoClicks")
		xml.url("ClickThrough", l.clickThrough)
		xml.end()
		xml.start("MediaFiles")
		for _, m := range l.media {
			delivery := "progressive"
			if m.streaming {
				delivery = "streaming"
			}
			xml.url("MediaFile", m.url,
				attribute{"delivery", delivery},
				attribute{"type", m.kind},
				attribute{"width", strconv.Itoa(m.width)},
				attribute{"height", strconv.Itoa(m.height)},
				attribute{"bitrate", strconv.Itoa(m.bitrate)},
			)
		}
		xml.end()
	}
	for range 3 {
		xml.end()
	}
}

func writeExtensions(xml *xmlWriter) {
	xml.start("Extensions")
	xml.raw("<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>")
	xml.raw("<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>")
	xml.end()
}

// --- Reading

// readDocument returns nil if there is no ad, and an *xmlError if the text is faulty.
func readDocument(text string) (*ad, error) {
	r := &xmlReader{text: text}
	var found *ad
	for {
		root, err := r.nextChild()
		if root == nil || err != nil {
			return found, err
		}
		for {
			t, err := r.nextChild()
			if err != nil {
				return nil, err
			}
			if t == nil {
				break
			}
			if t.name != "Ad" {
				if err := r.skip(); err != nil {
					return nil, err
				}
				continue
			}
			if found, err = readAd(r, t); err != nil {
				return nil, err
			}
		}
	}
}

func readAd(r *xmlReader, t *tag) (*ad, error) {
	id, err := r.attribute(t, "id")
	if err != nil {
		return nil, err
	}
	var found *ad
	for {
		t, err := r.nextChild()
		if t == nil || err != nil {
			return found, err
		}
		switch t.name {
		case "Wrapper":
			follow, attributeErr := r.attribute(t, "followAdditionalWrappers")
			if attributeErr != nil {
				return nil, attributeErr
			}
			found, err = readBody(r, id, &wrapper{mayFollow: follow == "true"})
		case "InLine":
			found, err = readBody(r, id, &inline{})
		default:
			err = r.skip()
		}
		if err != nil {
			return nil, err
		}
	}
}

func readBody(r *xmlReader, id string, b body) (*ad, error) {
	a := &ad{id: id, body: b}
	w, _ := b.(*wrapper)
	in, _ := b.(*inline)
	for {
		t, err := r.nextChild()
		if t == nil || err != nil {
			return a, err
		}
		switch {
		case t.name == "AdSystem":
			a.system, err = r.readText()
		case t.name == "Error":
			err = readInto(r, &a.errors)
		case t.name == "Impression":
			err = readInto(r, &a.impressions)
		case t.name == "Creatives":
			err = a.linear.read(r)
		case w != nil && t.name == "VASTAdTagURI":
			w.next, err = r.readText()
		case in != nil && t.name == "AdTitle":
			in.title, err = r.readText()
		case in != nil && t.name == "Advertiser":
			in.advertiser, err = r.readText()
		case in != nil && t.name == "Pricing":
			in.priceCents, err = readPrice(r)
		default:
			err = r.skip()
		}
		if err != nil {
			return nil, err
		}
	}
}

func readInto(r *xmlReader, texts *[]string) error {
	text, err := r.readText()
	*texts = append(*texts, text)
	return err
}

// read reads the rest of the open element, and what is in the containers below it.
func (l *linear) read(r *xmlReader) error {
	for {
		t, err := r.nextChild()
		if t == nil || err != nil {
			return err
		}
		switch t.name {
		case "Creative", "Linear", "TrackingEvents", "VideoClicks", "MediaFiles":
			err = l.read(r)
		case "Duration":
			l.seconds, err = readDuration(r)
		case "ClickThrough":
			l.clickThrough, err = r.readText()
		case "Tracking":
			var found tracking
			found, err = readTracking(r, t)
			l.trackings = append(l.trackings, found)
		case "MediaFile":
			var found media
			found, err = readMedia(r, t)
			l.media = append(l.media, found)
		default:
			err = r.skip()
		}
		if err != nil {
			return err
		}
	}
}

func readTracking(r *xmlReader, t *tag) (tracking, error) {
	event, err := r.attribute(t, "event")
	if err != nil {
		return tracking{}, err
	}
	url, err := r.readText()
	return tracking{event, url}, err
}

func readMedia(r *xmlReader, t *tag) (media, error) {
	var m media
	var err error
	if m.kind, err = r.attribute(t, "type"); err != nil {
		return m, err
	}
	delivery, err := r.attribute(t, "delivery")
	if err != nil {
		return m, err
	}
	m.streaming = delivery == "streaming"
	if m.width, err = readWhole(r, t, "width"); err != nil {
		return m, err
	}
	if m.height, err = readWhole(r, t, "height"); err != nil {
		return m, err
	}
	if m.bitrate, err = readWhole(r, t, "bitrate"); err != nil {
		return m, err
	}
	m.url, err = r.readText()
	return m, err
}

func readWhole(r *xmlReader, t *tag, name string) (int, error) {
	digits, err := r.attribute(t, name)
	if err != nil {
		return 0, err
	}
	return toWhole(r, digits)
}

func toWhole(r *xmlReader, digits string) (int, error) {
	n, err := strconv.ParseUint(digits, 10, 32)
	if err != nil {
		return 0, r.fail(faultValue)
	}
	return int(n), nil
}

func readPrice(r *xmlReader) (int, error) {
	text, err := r.readText()
	if err != nil {
		return 0, err
	}
	whole, cents, found := strings.Cut(text, ".")
	if !found || len(cents) != 2 {
		return 0, r.fail(faultValue)
	}
	w, err := toWhole(r, whole)
	if err != nil {
		return 0, err
	}
	c, err := toWhole(r, cents)
	return w*100 + c, err
}

func readDuration(r *xmlReader) (int, error) {
	text, err := r.readText()
	if err != nil {
		return 0, err
	}
	parts := strings.Split(text, ":")
	if len(parts) != 3 {
		return 0, r.fail(faultValue)
	}
	seconds := 0
	for _, part := range parts {
		n, err := toWhole(r, part)
		if err != nil {
			return 0, err
		}
		seconds = seconds*60 + n
	}
	return seconds, nil
}
