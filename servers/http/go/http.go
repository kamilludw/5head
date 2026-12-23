// Package web is the little that the three services share.
package web

import (
	"encoding/json/v2"
	"log"
	"net/http"
	"os"
)

type Error struct {
	Error string `json:"error"`
}

type OK struct {
	OK bool `json:"ok"`
}

// NewMux answers /healthz and unknown routes.
func NewMux() *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { WriteJSON(w, 200, OK{true}) })
	mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) { NotFound(w) })
	return mux
}

func Listen(mux *http.ServeMux) {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	log.Fatal(http.ListenAndServe(":"+port, mux))
}

func NotFound(w http.ResponseWriter) { WriteJSON(w, 404, Error{"not_found"}) }

func BadRequest(w http.ResponseWriter) { WriteJSON(w, 400, Error{"bad_request"}) }

func WriteJSON(w http.ResponseWriter, status int, body any) {
	encoded, err := json.Marshal(body)
	if err != nil {
		log.Print(err)
		status, encoded = 500, []byte(`{"error":"internal"}`)
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(encoded)
}
