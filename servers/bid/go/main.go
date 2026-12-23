package main

import (
	"bytes"
	"context"
	"encoding/json/v2"
	"io"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	web "fivehead/servers/http/go"
)

const (
	failuresToOpen = 10
	openFor        = time.Second
)

type breaker struct {
	mu        sync.Mutex
	failures  int
	openUntil time.Time
}

func (b *breaker) allows(now time.Time) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return !now.Before(b.openUntil)
}

func (b *breaker) record(succeeded bool, now time.Time) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if succeeded {
		b.failures = 0
		return
	}
	b.failures++
	if b.failures >= failuresToOpen {
		b.openUntil = now.Add(openFor)
	}
}

type dsp struct {
	index   int
	url     string
	breaker breaker
}

type bidRequest struct {
	ID         *string `json:"id"`
	ScreenID   *int    `json:"screenId"`
	FloorCents *int    `json:"floorCents"`
	Category   *int    `json:"category"`
}

type bid struct {
	Dsp        int    `json:"dsp"`
	AdID       string `json:"adId"`
	PriceCents int    `json:"priceCents"`
}

type outcomeKind int

const (
	failure outcomeKind = iota
	noBid
	priced
)

type outcome struct {
	kind outcomeKind
	bid  bid
}

type result struct {
	ID       string `json:"id"`
	Winner   *bid   `json:"winner"`
	Bids     int    `json:"bids"`
	NoBids   int    `json:"noBids"`
	Failures int    `json:"failures"`
	Skipped  int    `json:"skipped"`
}

type exchange struct {
	client   *http.Client
	deadline time.Duration
	dsps     []*dsp
}

func (x *exchange) handleBid(w http.ResponseWriter, r *http.Request) {
	var request bidRequest
	err := json.UnmarshalRead(r.Body, &request)
	if err != nil || request.ID == nil || request.ScreenID == nil || request.FloorCents == nil || request.Category == nil {
		web.BadRequest(w)
		return
	}
	payload, err := json.Marshal(request)
	if err != nil {
		web.BadRequest(w)
		return
	}

	now := time.Now()
	var open []*dsp
	for _, d := range x.dsps {
		if d.breaker.allows(now) {
			open = append(open, d)
		}
	}
	ctx, cancel := context.WithDeadline(r.Context(), now.Add(x.deadline))
	defer cancel()
	outcomes := make([]outcome, len(open))
	var wg sync.WaitGroup
	for i, d := range open {
		wg.Go(func() {
			outcomes[i] = x.ask(ctx, d, payload, *request.FloorCents)
			d.breaker.record(outcomes[i].kind != failure, time.Now())
		})
	}
	wg.Wait()

	settled := settle(outcomes, *request.FloorCents)
	settled.ID = *request.ID
	settled.Skipped = len(x.dsps) - len(open)
	web.WriteJSON(w, 200, settled)
}

func (x *exchange) ask(ctx context.Context, d *dsp, payload []byte, floorCents int) outcome {
	request, err := http.NewRequestWithContext(ctx, "POST", d.url, bytes.NewReader(payload))
	if err != nil {
		return outcome{kind: failure}
	}
	request.Header.Set("Content-Type", "application/json")
	response, err := x.client.Do(request)
	if err != nil {
		return outcome{kind: failure}
	}
	defer response.Body.Close()
	body, err := io.ReadAll(response.Body)
	if err != nil {
		return outcome{kind: failure}
	}
	if response.StatusCode == 204 {
		return outcome{kind: noBid}
	}
	var answer struct {
		PriceCents *int    `json:"priceCents"`
		AdID       *string `json:"adId"`
	}
	if response.StatusCode != 200 || json.Unmarshal(body, &answer) != nil || answer.PriceCents == nil || answer.AdID == nil {
		return outcome{kind: failure}
	}
	if *answer.PriceCents < floorCents {
		return outcome{kind: noBid}
	}
	return outcome{priced, bid{d.index, *answer.AdID, *answer.PriceCents}}
}

func settle(outcomes []outcome, floorCents int) result {
	var r result
	second := floorCents
	for _, o := range outcomes {
		switch o.kind {
		case noBid:
			r.NoBids++
		case failure:
			r.Failures++
		case priced:
			r.Bids++
			if r.Winner == nil || o.bid.PriceCents > r.Winner.PriceCents {
				if r.Winner != nil {
					second = r.Winner.PriceCents
				}
				r.Winner = &o.bid
			} else {
				second = max(second, o.bid.PriceCents)
			}
		}
	}
	if r.Winner != nil {
		r.Winner.PriceCents = second
	}
	return r
}

func main() {
	deadlineMs := 50
	if value := os.Getenv("DEADLINE_MS"); value != "" {
		n, err := strconv.Atoi(value)
		if err != nil {
			log.Fatal(err)
		}
		deadlineMs = n
	}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	// The default keeps 2 idle connections per host, which would reconnect on almost every request.
	transport.MaxIdleConns = 0
	transport.MaxIdleConnsPerHost = 1000
	x := &exchange{
		client:   &http.Client{Transport: transport},
		deadline: time.Duration(deadlineMs) * time.Millisecond,
	}
	for url := range strings.SplitSeq(os.Getenv("DSPS"), ",") {
		if url != "" {
			x.dsps = append(x.dsps, &dsp{index: len(x.dsps), url: url})
		}
	}
	mux := web.NewMux()
	mux.HandleFunc("POST /bid", x.handleBid)
	web.Listen(mux)
}
