package main

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"sync"

	"github.com/coder/websocket"

	web "fivehead/servers/http/go"
)

// queueLength is how many messages a slow client may fall behind before it is dropped.
const queueLength = 16

type hub struct {
	mu      sync.Mutex
	clients map[*client]struct{}
}

type client struct {
	queue chan []byte
	drop  context.CancelFunc
}

func (h *hub) join(ctx context.Context) (context.Context, *client) {
	ctx, cancel := context.WithCancel(ctx)
	c := &client{make(chan []byte, queueLength), cancel}
	h.mu.Lock()
	h.clients[c] = struct{}{}
	h.mu.Unlock()
	return ctx, c
}

func (h *hub) leave(c *client) {
	c.drop()
	h.mu.Lock()
	delete(h.clients, c)
	h.mu.Unlock()
}

func (h *hub) broadcast(message []byte) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for c := range h.clients {
		c.send(message)
	}
}

func (c *client) send(message []byte) {
	select {
	case c.queue <- message:
	default:
		c.drop()
	}
}

func (h *hub) serveSocket(w http.ResponseWriter, r *http.Request) {
	socket, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer socket.CloseNow()
	ctx, c := h.join(context.WithoutCancel(r.Context()))
	defer h.leave(c)
	go func() {
		defer c.drop()
		for {
			select {
			case message := <-c.queue:
				if socket.Write(ctx, websocket.MessageText, message) != nil {
					return
				}
			case <-ctx.Done():
				return
			}
		}
	}()
	for {
		_, message, err := socket.Read(ctx)
		if err != nil {
			return
		}
		c.send(message)
	}
}

func (h *hub) serveEvents(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	stream := http.NewResponseController(w)
	if stream.Flush() != nil {
		return
	}
	ctx, c := h.join(r.Context())
	defer h.leave(c)
	for {
		select {
		case message := <-c.queue:
			if _, err := fmt.Fprintf(w, "data: %s\n\n", message); err != nil || stream.Flush() != nil {
				return
			}
		case <-ctx.Done():
			return
		}
	}
}

func main() {
	h := &hub{clients: map[*client]struct{}{}}
	mux := web.NewMux()
	mux.HandleFunc("GET /ws", h.serveSocket)
	mux.HandleFunc("GET /events", h.serveEvents)
	mux.HandleFunc("POST /broadcast", func(w http.ResponseWriter, r *http.Request) {
		message, err := io.ReadAll(r.Body)
		if err != nil {
			web.BadRequest(w)
			return
		}
		h.broadcast(message)
		web.WriteJSON(w, 200, web.OK{OK: true})
	})
	web.Listen(mux)
}
