package main

import (
	"fmt"
	"slices"
)

type export struct {
	Network    string   `json:"network"`
	ExportedAt string   `json:"exportedAt"`
	Screens    []screen `json:"screens"`
}

type screen struct {
	Code              string    `json:"code"`
	Name              string    `json:"name"`
	Place             place     `json:"place"`
	Venue             string    `json:"venue"`
	Size              size      `json:"size"`
	FloorCents        int       `json:"floorCents"`
	WeeklyImpressions int       `json:"weeklyImpressions"`
	ClosedUntil       *string   `json:"closedUntil"`
	Tags              []string  `json:"tags"`
	Bookings          []booking `json:"bookings"`
}

type place struct {
	Country string  `json:"country"`
	City    string  `json:"city"`
	Lat     float64 `json:"lat"`
	Lon     float64 `json:"lon"`
}

type size struct {
	Width  int `json:"width"`
	Height int `json:"height"`
}

type booking struct {
	Campaign   string  `json:"campaign"`
	Advertiser string  `json:"advertiser"`
	Status     status  `json:"status"`
	From       string  `json:"from"`
	To         string  `json:"to"`
	Share      float64 `json:"share"`
	CPMCents   int     `json:"cpmCents"`
}

type status string

const (
	draft     status = "draft"
	confirmed status = "confirmed"
	live      status = "live"
	cancelled status = "cancelled"
)

func (s *status) UnmarshalText(text []byte) error {
	*s = status(text)
	if !slices.Contains([]status{draft, confirmed, live, cancelled}, *s) {
		return fmt.Errorf("unknown status: %s", text)
	}
	return nil
}
