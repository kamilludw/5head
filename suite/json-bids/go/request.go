package main

import "encoding/json/v2"

// bidRequest is the incoming dialect; fields the adapter has no use for are left out.
type bidRequest struct {
	ID     *string  `json:"id"`
	At     *int     `json:"at"`
	Tmax   *int     `json:"tmax"`
	Cur    []string `json:"cur"`
	Bcat   []string `json:"bcat"`
	Badv   []string `json:"badv"`
	Test   int      `json:"test"`
	Dooh   dooh     `json:"dooh"`
	Device device   `json:"device"`
	Imp    []imp    `json:"imp"`
	Source source   `json:"source"`
}

type dooh struct {
	ID        *string  `json:"id"`
	Name      *string  `json:"name"`
	Venuetype []string `json:"venuetype"`
	Publisher struct {
		ID *string `json:"id"`
	} `json:"publisher"`
}

type device struct {
	pixels
	Geo struct {
		Lat     *int    `json:"lat"`
		Lon     *int    `json:"lon"`
		Country string  `json:"country"`
		City    *string `json:"city"`
	} `json:"geo"`
}

type pixels struct {
	W *int `json:"w"`
	H *int `json:"h"`
}

type source struct {
	Schain struct {
		Nodes []struct {
			Asi string `json:"asi"`
			Sid string `json:"sid"`
		} `json:"nodes"`
	} `json:"schain"`
}

type imp struct {
	ID          string  `json:"id"`
	Bidfloor    *int    `json:"bidfloor"`
	Bidfloorcur *string `json:"bidfloorcur"`
	Dt          *int    `json:"dt"`
	Qty         *struct {
		Multiplier int `json:"multiplier"`
	} `json:"qty"`
	Video  *video  `json:"video"`
	Banner *banner `json:"banner"`
	Pmp    struct {
		PrivateAuction int    `json:"private_auction"`
		Deals          []deal `json:"deals"`
	} `json:"pmp"`
}

type video struct {
	pixels
	Mimes       []string `json:"mimes"`
	Minduration *int     `json:"minduration"`
	Maxduration *int     `json:"maxduration"`
}

type banner struct {
	pixels
	Mimes []string `json:"mimes"`
}

type deal struct {
	ID       string   `json:"id"`
	Bidfloor *int     `json:"bidfloor"`
	At       int      `json:"at"`
	Wseat    []string `json:"wseat"`
}

// parseRequest fails if the text is not JSON or a field has the wrong type.
func parseRequest(text []byte) (*bidRequest, error) {
	var request bidRequest
	if err := json.Unmarshal(text, &request); err != nil {
		return nil, err
	}
	return &request, nil
}
