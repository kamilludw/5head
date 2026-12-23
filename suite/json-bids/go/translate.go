package main

import (
	"fmt"
	"slices"
	"strings"
)

type auction string

const (
	firstPrice  auction = "first_price"
	secondPrice auction = "second_price"
	fixed       auction = "fixed"
)

// partnerRequest is the outgoing dialect.
type partnerRequest struct {
	RequestID  string   `json:"requestId"`
	ReceivedAt int      `json:"receivedAt"`
	RespondBy  int      `json:"respondBy"`
	Auction    auction  `json:"auction"`
	Currency   string   `json:"currency"`
	Test       bool     `json:"test"`
	Screen     screen   `json:"screen"`
	Spots      []spot   `json:"spots"`
	Blocked    blocked  `json:"blocked"`
	Sellers    []string `json:"sellers"`
	Totals     totals   `json:"totals"`
}

type screen struct {
	Code      string  `json:"code"`
	Name      *string `json:"name,omitzero"`
	Publisher *string `json:"publisher,omitzero"`
	Venue     string  `json:"venue"`
	Country   string  `json:"country,omitzero"`
	City      *string `json:"city,omitzero"`
	Lat       *int    `json:"lat,omitzero"`
	Lon       *int    `json:"lon,omitzero"`
	size
}

type size struct {
	Resolution  string `json:"resolution,omitzero"`
	Orientation string `json:"orientation,omitzero"`
}

type spot struct {
	Spot             string        `json:"spot"`
	Media            string        `json:"media"`
	Mimes            []string      `json:"mimes"`
	Seconds          [2]int        `json:"seconds"`
	FloorMicros      int           `json:"floorMicros"`
	ImpressionsMilli int           `json:"impressionsMilli"`
	PlayAt           int           `json:"playAt"`
	Open             bool          `json:"open"`
	Deals            []partnerDeal `json:"deals"`
}

type partnerDeal struct {
	Deal        string   `json:"deal"`
	FloorMicros int      `json:"floorMicros"`
	Pricing     auction  `json:"pricing"`
	Seats       []string `json:"seats"`
}

type blocked struct {
	Categories  []string `json:"categories"`
	Advertisers []string `json:"advertisers"`
}

type totals struct {
	Spots            int `json:"spots"`
	ImpressionsMilli int `json:"impressionsMilli"`
	MinSpendMicros   int `json:"minSpendMicros"`
}

type reason string

const (
	malformed           reason = "malformed"
	missingID           reason = "missing_id"
	missingScreen       reason = "missing_screen"
	timeoutTooShort     reason = "timeout_too_short"
	unsupportedAuction  reason = "unsupported_auction"
	unsupportedCurrency reason = "unsupported_currency"
	unknownVenue        reason = "unknown_venue"
	noUsableSpot        reason = "no_usable_spot"
)

type rejection struct {
	RequestID *string `json:"requestId,omitzero"`
	Rejected  reason  `json:"rejected"`
}

var (
	auctions = map[int]auction{1: firstPrice, 2: secondPrice, 3: fixed}
	eurRates = map[string]int{"EUR": 1_000_000, "GBP": 1_172_000, "DKK": 134_000, "NOK": 85_300, "SEK": 88_100}
	venues   = map[string]string{
		"transit.airports":       "airport",
		"transit.buses.shelter":  "bus_shelter",
		"transit.subway":         "metro",
		"transit.train_stations": "rail",
		"retail.gas_stations":    "petrol",
		"retail.grocery":         "supermarket",
		"retail.malls":           "mall",
		"retail.convenience":     "retail",
		"outdoor.urban_panels":   "street",
		"health.gyms":            "gym",
		"education.colleges":     "university",
		"office.lobbies":         "office",
		"leisure.bars":           "pub",
		"leisure.cafes":          "cafe",
		"leisure.cinemas":        "cinema",
		"leisure.stadiums":       "stadium",
	}
	countries = map[string]string{
		"AUT": "AT",
		"BEL": "BE",
		"DNK": "DK",
		"EST": "EE",
		"ESP": "ES",
		"FIN": "FI",
		"FRA": "FR",
		"GBR": "GB",
		"IRL": "IE",
		"NLD": "NL",
		"NOR": "NO",
		"SWE": "SE",
	}
	categories = map[string]string{
		"IAB7":  "health",
		"IAB8":  "alcohol",
		"IAB9":  "gambling",
		"IAB11": "politics",
		"IAB14": "dating",
		"IAB23": "religion",
		"IAB25": "adult",
	}
)

const (
	minTimeoutMs       = 80
	networkMarginMs    = 20
	defaultFloorMicros = 500_000
)

// translate returns either the partner's request or why there is none.
func translate(text []byte, receivedAt int) (*partnerRequest, *rejection) {
	request, err := parseRequest(text)
	if err != nil {
		return nil, &rejection{Rejected: malformed}
	}
	if request.ID == nil {
		return nil, &rejection{Rejected: missingID}
	}
	if request.Dooh.ID == nil {
		return nil, &rejection{request.ID, missingScreen}
	}
	timeout := valueOr(request.Tmax, 300)
	if timeout < minTimeoutMs {
		return nil, &rejection{request.ID, timeoutTooShort}
	}
	kind, ok := auctions[valueOr(request.At, 2)]
	if !ok {
		return nil, &rejection{request.ID, unsupportedAuction}
	}
	currency := "EUR"
	if len(request.Cur) > 0 {
		currency = request.Cur[0]
	}
	if _, ok := eurRates[currency]; !ok {
		return nil, &rejection{request.ID, unsupportedCurrency}
	}
	venue := firstKnown(request.Dooh.Venuetype, venues)
	if venue == "" {
		return nil, &rejection{request.ID, unknownVenue}
	}

	var spots []spot
	var sum totals
	dimensions := sizeOf(request.Device.pixels)
	for i := range request.Imp {
		in := &request.Imp[i]
		s, ok := toSpot(in, kind, currency, receivedAt)
		if !ok {
			continue
		}
		spots = append(spots, s)
		sum.Spots++
		sum.ImpressionsMilli += s.ImpressionsMilli
		sum.MinSpendMicros += scale(s.FloorMicros, s.ImpressionsMilli)
		if dimensions == (size{}) {
			dimensions = sizeOf(in.pixels())
		}
	}
	if len(spots) == 0 {
		return nil, &rejection{request.ID, noUsableSpot}
	}

	var sellers []string
	for _, node := range request.Source.Schain.Nodes {
		sellers = append(sellers, node.Asi+"/"+node.Sid)
	}
	geo := &request.Device.Geo
	return &partnerRequest{
		RequestID:  *request.ID,
		ReceivedAt: receivedAt,
		RespondBy:  receivedAt + timeout - networkMarginMs,
		Auction:    kind,
		Currency:   "EUR",
		Test:       request.Test == 1,
		Screen: screen{
			Code:      *request.Dooh.ID,
			Name:      request.Dooh.Name,
			Publisher: request.Dooh.Publisher.ID,
			Venue:     venue,
			Country:   countries[geo.Country],
			City:      geo.City,
			Lat:       geo.Lat,
			Lon:       geo.Lon,
			size:      dimensions,
		},
		Spots:   spots,
		Blocked: blocked{blockedCategories(request.Bcat), request.Badv},
		Sellers: sellers,
		Totals:  sum,
	}, nil
}

func (i *imp) pixels() pixels {
	switch {
	case i.Video != nil:
		return i.Video.pixels
	case i.Banner != nil:
		return i.Banner.pixels
	default:
		return pixels{}
	}
}

func sizeOf(p pixels) size {
	if p.W == nil || p.H == nil {
		return size{}
	}
	orientation := "landscape"
	if *p.H > *p.W {
		orientation = "portrait"
	}
	return size{fmt.Sprintf("%dx%d", *p.W, *p.H), orientation}
}

// toSpot reports false if the spot is not usable.
func toSpot(in *imp, kind auction, currency string, receivedAt int) (spot, bool) {
	s := spot{Spot: in.ID, Seconds: [2]int{5, 15}, PlayAt: receivedAt + 60_000, Open: in.Pmp.PrivateAuction != 1}
	switch {
	case in.Video != nil:
		s.Media, s.Mimes = "video", in.Video.Mimes
		s.Seconds = [2]int{valueOr(in.Video.Minduration, 5), valueOr(in.Video.Maxduration, 15)}
	case in.Banner != nil:
		s.Media, s.Mimes = "image", in.Banner.Mimes
	default:
		return spot{}, false
	}
	rate, ok := eurRates[valueOr(in.Bidfloorcur, currency)]
	if !ok || valueOr(in.Bidfloor, 0) < 0 || s.Seconds[0] > s.Seconds[1] {
		return spot{}, false
	}
	s.FloorMicros = defaultFloorMicros
	if in.Bidfloor != nil {
		s.FloorMicros = scale(*in.Bidfloor, rate)
	}
	s.ImpressionsMilli = 1000
	if in.Qty != nil {
		s.ImpressionsMilli = in.Qty.Multiplier
	}
	if in.Dt != nil {
		s.PlayAt = *in.Dt * 1000
	}
	for _, d := range in.Pmp.Deals {
		s.Deals = append(s.Deals, toDeal(d, kind, rate, s.FloorMicros))
	}
	return s, true
}

func toDeal(d deal, kind auction, rate, spotFloor int) partnerDeal {
	result := partnerDeal{Deal: d.ID, FloorMicros: spotFloor, Pricing: kind, Seats: d.Wseat}
	if d.Bidfloor != nil {
		result.FloorMicros = scale(*d.Bidfloor, rate)
	}
	if pricing, ok := auctions[d.At]; ok {
		result.Pricing = pricing
	}
	return result
}

// scale is a * b / 1_000_000, rounded down for positive numbers.
func scale(a, b int) int { return a * b / 1_000_000 }

func valueOr[T any](value *T, fallback T) T {
	if value == nil {
		return fallback
	}
	return *value
}

func firstKnown(names []string, known map[string]string) string {
	for _, name := range names {
		if value, ok := known[name]; ok {
			return value
		}
	}
	return ""
}

func blockedCategories(codes []string) []string {
	var result []string
	for _, code := range codes {
		group, _, _ := strings.Cut(code, "-")
		if category, ok := categories[group]; ok && !slices.Contains(result, category) {
			result = append(result, category)
		}
	}
	return result
}
