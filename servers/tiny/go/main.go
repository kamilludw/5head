package main

import (
	"encoding/json/v2"
	"net/http"
	"sync"

	web "fivehead/servers/http/go"
)

type entry struct {
	Key     string `json:"key"`
	Value   string `json:"value"`
	Version int    `json:"version"`
}

func main() {
	var mu sync.RWMutex
	entries := map[string]entry{}

	mux := web.NewMux()
	mux.HandleFunc("GET /kv/{key}", func(w http.ResponseWriter, r *http.Request) {
		mu.RLock()
		found, ok := entries[r.PathValue("key")]
		mu.RUnlock()
		if !ok {
			web.NotFound(w)
			return
		}
		web.WriteJSON(w, 200, found)
	})
	mux.HandleFunc("PUT /kv/{key}", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Value *string `json:"value"`
		}
		if err := json.UnmarshalRead(r.Body, &body); err != nil || body.Value == nil {
			web.BadRequest(w)
			return
		}
		key := r.PathValue("key")
		mu.Lock()
		version := entries[key].Version + 1
		entries[key] = entry{key, *body.Value, version}
		mu.Unlock()
		web.WriteJSON(w, 200, struct {
			Key     string `json:"key"`
			Version int    `json:"version"`
		}{key, version})
	})
	web.Listen(mux)
}
