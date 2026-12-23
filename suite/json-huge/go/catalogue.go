package main

import (
	"encoding/json/v2"
	"fmt"
	"slices"
)

type catalogue struct {
	Owner       string    `json:"owner"`
	GeneratedAt int       `json:"generatedAt"`
	Networks    []network `json:"networks"`
}

type network struct {
	ID      int     `json:"id"`
	Name    string  `json:"name"`
	Contact contact `json:"contact"`
	Sites   []site  `json:"sites"`
}

type contact struct {
	Email string  `json:"email"`
	Phone *string `json:"phone"`
}

type site struct {
	Ref      string  `json:"ref"`
	Address  address `json:"address"`
	Venue    string  `json:"venue"`
	Position [2]int  `json:"position"` // latitude and longitude in millionths of a degree
	Notes    *string `json:"notes"`
	Panels   []panel `json:"panels"`
}

type address struct {
	Street  string  `json:"street"`
	Zip     *string `json:"zip"`
	City    string  `json:"city"`
	Country string  `json:"country"`
}

type panel struct {
	Code      string   `json:"code"`
	Label     *string  `json:"label"`
	Size      [2]int   `json:"size"`
	Audio     bool     `json:"audio"`
	Installed *string  `json:"installed"`
	Hours     [][2]int `json:"hours"` // opening and closing hour, Monday first
	Rates     []rate   `json:"rates"`
	Weekly    int      `json:"weekly"`
	Blocked   []int    `json:"blocked"`
	Tags      []string `json:"tags"`
	Photos    []photo  `json:"photos,omitzero"`
}

type rate struct {
	Daypart  daypart `json:"daypart"`
	CPM      int     `json:"cpm"`
	MinSpend *int    `json:"minSpend"`
}

type photo struct {
	URL    string `json:"url"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
}

type daypart string

const (
	morning daypart = "morning"
	day     daypart = "day"
	evening daypart = "evening"
	night   daypart = "night"
)

var dayparts = []daypart{morning, day, evening, night}

func (d *daypart) UnmarshalText(text []byte) error {
	*d = daypart(text)
	if !slices.Contains(dayparts, *d) {
		return fmt.Errorf("unknown daypart: %s", text)
	}
	return nil
}

func parseCatalogue(text []byte) (*catalogue, error) {
	var c catalogue
	if err := json.Unmarshal(text, &c); err != nil {
		return nil, fmt.Errorf("parse catalogue: %w", err)
	}
	return &c, nil
}
