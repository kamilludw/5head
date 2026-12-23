package main

import (
	"context"
	"encoding/json/v2"
	"errors"
	"fmt"
	"log"
	"net/http"
	"regexp"
	"slices"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type apiError struct {
	status int
	code   string
}

func (e *apiError) Error() string { return e.code }

var (
	errBadRequest   = &apiError{400, "bad_request"}
	errUnauthorized = &apiError{401, "unauthorized"}
	errForbidden    = &apiError{403, "forbidden"}
	errNotFound     = &apiError{404, "not_found"}
	errNameTaken    = &apiError{409, "name_taken"}
	errMarketClosed = &apiError{409, "market_closed"}
	errOrderNotOpen = &apiError{409, "order_not_open"}
	errInsufficient = &apiError{422, "insufficient_funds"}
)

type market struct {
	ID        int     `json:"id"`
	Slug      string  `json:"slug"`
	Question  string  `json:"question"`
	Category  string  `json:"category"`
	Status    string  `json:"status"`
	Outcome   *string `json:"outcome"`
	LastPrice *int    `json:"lastPrice"`
	Volume    int     `json:"volume"`
}

type order struct {
	ID        int    `json:"id"`
	MarketID  int    `json:"marketId"`
	Outcome   string `json:"outcome"`
	Price     int    `json:"price"`
	Qty       int    `json:"qty"`
	Remaining int    `json:"remaining"`
	Status    string `json:"status"`
}

const (
	marketColumns  = "id, slug, question, category, status, outcome, last_price, volume"
	newUserBalance = 1_000_000
)

type app struct {
	db     *pgxpool.Pool
	secret string
}

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func (a *app) routes() http.Handler {
	mux := http.NewServeMux()
	handle := func(pattern string, handler func(*http.Request) (int, any, error)) {
		mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) {
			status, body, err := handler(r)
			if err != nil {
				writeError(w, err)
				return
			}
			writeJSON(w, status, body)
		})
	}
	handle("GET /healthz", func(*http.Request) (int, any, error) {
		return 200, struct {
			OK bool `json:"ok"`
		}{true}, nil
	})
	handle("POST /users", a.createUser)
	handle("GET /markets", a.listMarkets)
	handle("GET /markets/{id}", a.getMarket)
	handle("POST /markets/{id}/orders", a.placeOrder)
	handle("DELETE /orders/{id}", a.cancelOrder)
	handle("GET /me/portfolio", a.portfolio)
	handle("GET /markets/{id}/analytics", a.analytics)
	handle("POST /markets/{id}/simulate", a.simulate)
	handle("POST /markets/{id}/resolve", a.resolveMarket)
	mux.HandleFunc("GET /markets/{id}/trades.csv", a.exportTrades)
	mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) { writeError(w, errNotFound) })
	return mux
}

func (a *app) createUser(r *http.Request) (int, any, error) {
	var body struct {
		Name *string `json:"name"`
	}
	if err := decode(r, &body); err != nil {
		return 0, nil, err
	}
	if body.Name == nil || !validName.MatchString(*body.Name) {
		return 0, nil, errBadRequest
	}
	var id int
	err := a.db.QueryRow(r.Context(),
		"INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id",
		*body.Name, newUserBalance).Scan(&id)
	if err != nil {
		return 0, nil, whenNoRows(err, errNameTaken)
	}
	return 201, struct {
		ID      int    `json:"id"`
		Name    string `json:"name"`
		Balance int    `json:"balance"`
		Token   string `json:"token"`
	}{id, *body.Name, newUserBalance, signToken(a.secret, id)}, nil
}

var validName = regexp.MustCompile(`^[a-z0-9_-]{1,40}$`)

func (a *app) listMarkets(r *http.Request) (int, any, error) {
	query := r.URL.Query()
	optional := func(name string) *string {
		if !query.Has(name) {
			return nil
		}
		value := query.Get(name)
		return &value
	}
	status := optional("status")
	if status != nil && *status != "open" && *status != "resolved" {
		return 0, nil, errBadRequest
	}
	after, err := queryInt(r, "after", 0, 0, 999_999_999)
	if err != nil {
		return 0, nil, err
	}
	limit, err := queryInt(r, "limit", 20, 1, 100)
	if err != nil {
		return 0, nil, err
	}
	rows, err := a.db.Query(r.Context(),
		"SELECT "+marketColumns+" FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4",
		after, status, optional("category"), limit)
	if err != nil {
		return 0, nil, err
	}
	markets, err := pgx.CollectRows(rows, pgx.RowToStructByPos[market])
	if err != nil {
		return 0, nil, err
	}
	result := struct {
		Markets []market `json:"markets"`
		Next    *int     `json:"next"`
	}{Markets: markets}
	if len(markets) == limit {
		result.Next = &markets[limit-1].ID
	}
	return 200, result, nil
}

type level struct {
	Price int `json:"price"`
	Qty   int `json:"qty"`
}

type book struct {
	Yes []level `json:"yes"`
	No  []level `json:"no"`
}

func (a *app) getMarket(r *http.Request) (int, any, error) {
	id, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	m, err := findMarket(r.Context(), a.db, id)
	if err != nil {
		return 0, nil, err
	}
	rows, err := a.db.Query(r.Context(),
		"SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC", id)
	if err != nil {
		return 0, nil, err
	}
	levels := book{Yes: []level{}, No: []level{}}
	var outcome string
	var l level
	_, err = pgx.ForEachRow(rows, []any{&outcome, &l.Price, &l.Qty}, func() error {
		side := &levels.No
		if outcome == "yes" {
			side = &levels.Yes
		}
		if len(*side) < 10 {
			*side = append(*side, l)
		}
		return nil
	})
	if err != nil {
		return 0, nil, err
	}
	return 200, struct {
		market
		Book book `json:"book"`
	}{m, levels}, nil
}

func (a *app) placeOrder(r *http.Request) (int, any, error) {
	userID, err := a.requireUser(r)
	if err != nil {
		return 0, nil, err
	}
	marketID, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	var body struct {
		Outcome *string `json:"outcome"`
		Price   *int    `json:"price"`
		Qty     *int    `json:"qty"`
	}
	if err := decode(r, &body); err != nil {
		return 0, nil, err
	}
	if !validOutcome(body.Outcome) || !inRange(body.Price, 1, 99) || !inRange(body.Qty, 1, 10_000) {
		return 0, nil, errBadRequest
	}
	outcome, price, qty := *body.Outcome, *body.Price, *body.Qty

	type fillJSON struct {
		TradeID int `json:"tradeId"`
		Price   int `json:"price"`
		Qty     int `json:"qty"`
	}
	result := struct {
		Order   order      `json:"order"`
		Fills   []fillJSON `json:"fills"`
		Balance int        `json:"balance"`
	}{Fills: []fillJSON{}}

	err = pgx.BeginFunc(r.Context(), a.db, func(tx pgx.Tx) error {
		ctx := r.Context()
		if err := lockOpenMarket(ctx, tx, marketID); err != nil {
			return err
		}
		var balance int
		err := tx.QueryRow(ctx, "SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE", userID).Scan(&balance)
		if err != nil {
			return whenNoRows(err, errUnauthorized)
		}
		if price*qty > balance {
			return errInsufficient
		}

		// Every maker has at least 1 remaining, so `qty` makers always suffice.
		rows, err := tx.Query(ctx,
			"SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5",
			marketID, opposite(outcome), 100-price, userID, qty)
		if err != nil {
			return err
		}
		makers, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (m maker, err error) {
			err = row.Scan(&m.orderID, &m.userID, &m.price, &m.remaining)
			return m, err
		})
		if err != nil {
			return err
		}
		fills, remaining, spent := matchOrder(price, qty, makers)
		status := "open"
		if remaining == 0 {
			status = "filled"
		}
		result.Order = order{0, marketID, outcome, price, qty, remaining, status}
		err = tx.QueryRow(ctx,
			"INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id",
			marketID, userID, outcome, price, qty, remaining, status).Scan(&result.Order.ID)
		if err != nil {
			return err
		}

		if len(fills) > 0 {
			n := len(fills)
			makerOrderIDs, makerIDs := make([]int, n), make([]int, n, n+1)
			quantities, yesPrices := make([]int, n, n+1), make([]int, n)
			outcomes := make([]string, n, n+1)
			for i, f := range fills {
				makerOrderIDs[i], makerIDs[i], quantities[i] = f.maker.orderID, f.maker.userID, f.qty
				outcomes[i] = opposite(outcome)
				yesPrices[i] = f.maker.price
				if outcome == "yes" {
					yesPrices[i] = f.takerPrice
				}
			}
			_, err = tx.Exec(ctx,
				"UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id",
				makerOrderIDs, quantities)
			if err != nil {
				return err
			}
			rows, err := tx.Query(ctx,
				"INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id",
				marketID, result.Order.ID, userID, outcome, makerOrderIDs, makerIDs, yesPrices, quantities)
			if err != nil {
				return err
			}
			tradeIDs, err := pgx.CollectRows(rows, pgx.RowTo[int])
			if err != nil {
				return err
			}
			for i, f := range fills {
				result.Fills = append(result.Fills, fillJSON{tradeIDs[i], f.takerPrice, f.qty})
			}
			filled := qty - remaining
			_, err = tx.Exec(ctx,
				"INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty",
				marketID, append(makerIDs, userID), append(outcomes, outcome), append(quantities, filled))
			if err != nil {
				return err
			}
			_, err = tx.Exec(ctx, "UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1",
				marketID, yesPrices[n-1], filled)
			if err != nil {
				return err
			}
		}
		result.Balance, err = credit(ctx, tx, userID, -spent)
		return err
	})
	return 201, result, err
}

func (a *app) cancelOrder(r *http.Request) (int, any, error) {
	userID, err := a.requireUser(r)
	if err != nil {
		return 0, nil, err
	}
	orderID, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	var result struct {
		Order   order `json:"order"`
		Balance int   `json:"balance"`
	}
	err = pgx.BeginFunc(r.Context(), a.db, func(tx pgx.Tx) error {
		ctx := r.Context()
		var marketID, ownerID int
		err := tx.QueryRow(ctx, "SELECT market_id, user_id FROM orders WHERE id = $1", orderID).Scan(&marketID, &ownerID)
		if err != nil {
			return whenNoRows(err, errNotFound)
		}
		if ownerID != userID {
			return errForbidden
		}
		_, err = tx.Exec(ctx, "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", marketID)
		if err != nil {
			return err
		}
		rows, err := tx.Query(ctx,
			"UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status", orderID)
		if err != nil {
			return err
		}
		result.Order, err = pgx.CollectExactlyOneRow(rows, pgx.RowToStructByPos[order])
		if err != nil {
			return whenNoRows(err, errOrderNotOpen)
		}
		result.Balance, err = credit(ctx, tx, userID, result.Order.Price*result.Order.Remaining)
		return err
	})
	return 200, result, err
}

func (a *app) portfolio(r *http.Request) (int, any, error) {
	userID, err := a.requireUser(r)
	if err != nil {
		return 0, nil, err
	}
	type position struct {
		MarketID int    `json:"marketId"`
		Slug     string `json:"slug"`
		Yes      int    `json:"yes"`
		No       int    `json:"no"`
		Value    int    `json:"value"`
	}
	type openOrder struct {
		ID        int    `json:"id"`
		MarketID  int    `json:"marketId"`
		Outcome   string `json:"outcome"`
		Price     int    `json:"price"`
		Remaining int    `json:"remaining"`
	}
	result := struct {
		Balance    int         `json:"balance"`
		Equity     int         `json:"equity"`
		Positions  []position  `json:"positions"`
		OpenOrders []openOrder `json:"openOrders"`
	}{}
	ctx := r.Context()
	err = a.db.QueryRow(ctx, "SELECT balance FROM users WHERE id = $1", userID).Scan(&result.Balance)
	if err != nil {
		return 0, nil, whenNoRows(err, errUnauthorized)
	}
	result.Equity = result.Balance

	rows, err := a.db.Query(ctx,
		"SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id", userID)
	if err != nil {
		return 0, nil, err
	}
	result.Positions, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (p position, err error) {
		var last *int
		err = row.Scan(&p.MarketID, &p.Slug, &p.Yes, &p.No, &last)
		price := 50
		if last != nil {
			price = *last
		}
		p.Value = p.Yes*price + p.No*(100-price)
		result.Equity += p.Value
		return p, err
	})
	if err != nil {
		return 0, nil, err
	}

	rows, err = a.db.Query(ctx,
		"SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC", userID)
	if err != nil {
		return 0, nil, err
	}
	result.OpenOrders, err = pgx.CollectRows(rows, pgx.RowToStructByPos[openOrder])
	for _, o := range result.OpenOrders {
		result.Equity += o.Price * o.Remaining
	}
	return 200, result, err
}

func (a *app) analytics(r *http.Request) (int, any, error) {
	id, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	bucket, err := queryInt(r, "bucket", 3600, 1, 86_400)
	if err != nil {
		return 0, nil, err
	}
	if _, err := findMarket(r.Context(), a.db, id); err != nil {
		return 0, nil, err
	}
	rows, err := a.db.Query(r.Context(),
		"SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000", id)
	if err != nil {
		return 0, nil, err
	}
	trades, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (t trade, err error) {
		err = row.Scan(&t.yesPrice, &t.qty, &t.makerID, &t.takerID, &t.takerOutcome, &t.t)
		return t, err
	})
	if err != nil {
		return 0, nil, err
	}
	slices.Reverse(trades)
	return 200, analyse(trades, bucket), nil
}

func (a *app) simulate(r *http.Request) (int, any, error) {
	id, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	var body struct {
		Paths *int `json:"paths"`
		Steps *int `json:"steps"`
		Seed  *int `json:"seed"`
	}
	if err := decode(r, &body); err != nil {
		return 0, nil, err
	}
	if !inRange(body.Paths, 1, 100_000) || !inRange(body.Steps, 1, 1000) || !inRange(body.Seed, 0, 4_294_967_295) {
		return 0, nil, errBadRequest
	}
	m, err := findMarket(r.Context(), a.db, id)
	if err != nil {
		return 0, nil, err
	}
	start := 50
	if m.LastPrice != nil {
		start = *m.LastPrice
	}
	return 200, simulate(start, *body.Paths, *body.Steps, uint32(*body.Seed)), nil
}

func (a *app) resolveMarket(r *http.Request) (int, any, error) {
	userID, err := a.requireUser(r)
	if err != nil {
		return 0, nil, err
	}
	if userID != 0 {
		return 0, nil, errForbidden
	}
	id, err := pathID(r)
	if err != nil {
		return 0, nil, err
	}
	var body struct {
		Outcome *string `json:"outcome"`
	}
	if err := decode(r, &body); err != nil {
		return 0, nil, err
	}
	if !validOutcome(body.Outcome) {
		return 0, nil, errBadRequest
	}
	var result struct {
		Market    market `json:"market"`
		PaidUsers int    `json:"paidUsers"`
		PaidTotal int    `json:"paidTotal"`
	}
	err = pgx.BeginFunc(r.Context(), a.db, func(tx pgx.Tx) error {
		ctx := r.Context()
		if err := lockOpenMarket(ctx, tx, id); err != nil {
			return err
		}
		rows, err := tx.Query(ctx,
			"UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount", id)
		if err != nil {
			return err
		}
		holdings, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (h holding, err error) {
			err = row.Scan(&h.userID, &h.amount)
			return h, err
		})
		if err != nil {
			return err
		}
		rows, err = tx.Query(ctx, "DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty", id)
		if err != nil {
			return err
		}
		var holderID, yes, no int
		_, err = pgx.ForEachRow(rows, []any{&holderID, &yes, &no}, func() error {
			winning := no
			if *body.Outcome == "yes" {
				winning = yes
			}
			holdings = append(holdings, holding{holderID, 100 * winning})
			return nil
		})
		if err != nil {
			return err
		}
		owed := payouts(holdings)
		userIDs, amounts := make([]int, len(owed)), make([]int, len(owed))
		for i, o := range owed {
			userIDs[i], amounts[i] = o.userID, o.amount
			result.PaidTotal += o.amount
		}
		result.PaidUsers = len(owed)
		if _, err = tx.Exec(ctx, "SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE", userIDs); err != nil {
			return err
		}
		_, err = tx.Exec(ctx,
			"UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id", userIDs, amounts)
		if err != nil {
			return err
		}
		rows, err = tx.Query(ctx,
			"UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING "+marketColumns, id, *body.Outcome)
		if err != nil {
			return err
		}
		result.Market, err = pgx.CollectExactlyOneRow(rows, pgx.RowToStructByPos[market])
		return err
	})
	return 200, result, err
}

func (a *app) exportTrades(w http.ResponseWriter, r *http.Request) {
	id, err := pathID(r)
	if err == nil {
		_, err = findMarket(r.Context(), a.db, id)
	}
	if err != nil {
		writeError(w, err)
		return
	}
	w.Header().Set("Content-Type", "text/csv")
	if _, err := w.Write([]byte("id,yes_price,qty,maker_id,taker_id,ts\n")); err != nil {
		return
	}
	for after := 0; ; {
		rows, err := a.db.Query(r.Context(),
			"SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000", id, after)
		if err != nil {
			abort(err)
		}
		var chunk []byte
		var price, qty, makerID, takerID, t int
		tag, err := pgx.ForEachRow(rows, []any{&after, &price, &qty, &makerID, &takerID, &t}, func() error {
			chunk = fmt.Appendf(chunk, "%d,%d,%d,%d,%d,%d\n", after, price, qty, makerID, takerID, t)
			return nil
		})
		if err != nil {
			abort(err)
		}
		if _, err := w.Write(chunk); err != nil {
			return
		}
		if tag.RowsAffected() < 1000 {
			return
		}
	}
}

// abort cuts the connection: the 200 has gone out, so a truncated body is the only way left to report an error.
func abort(err error) {
	log.Print(err)
	panic(http.ErrAbortHandler)
}

func (a *app) requireUser(r *http.Request) (int, error) {
	userID, ok := verifyToken(a.secret, r.Header.Get("Authorization"))
	if !ok {
		return 0, errUnauthorized
	}
	return userID, nil
}

func findMarket(ctx context.Context, q querier, id int) (market, error) {
	rows, err := q.Query(ctx, "SELECT "+marketColumns+" FROM markets WHERE id = $1", id)
	if err != nil {
		return market{}, err
	}
	m, err := pgx.CollectExactlyOneRow(rows, pgx.RowToStructByPos[market])
	return m, whenNoRows(err, errNotFound)
}

func lockOpenMarket(ctx context.Context, tx pgx.Tx, id int) error {
	var status string
	err := tx.QueryRow(ctx, "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", id).Scan(&status)
	if err != nil {
		return whenNoRows(err, errNotFound)
	}
	if status != "open" {
		return errMarketClosed
	}
	return nil
}

func credit(ctx context.Context, tx pgx.Tx, userID, amount int) (balance int, err error) {
	err = tx.QueryRow(ctx, "UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance", userID, amount).Scan(&balance)
	return balance, err
}

func whenNoRows(err error, replacement *apiError) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return replacement
	}
	return err
}

func pathID(r *http.Request) (int, error) {
	id, ok := parseID(r.PathValue("id"))
	if !ok {
		return 0, errNotFound
	}
	return id, nil
}

func queryInt(r *http.Request, name string, fallback, low, high int) (int, error) {
	query := r.URL.Query()
	if !query.Has(name) {
		return fallback, nil
	}
	n, ok := parseDigits(query.Get(name))
	if !ok || n < low || n > high {
		return 0, errBadRequest
	}
	return n, nil
}

func inRange(n *int, low, high int) bool { return n != nil && *n >= low && *n <= high }

func validOutcome(s *string) bool { return s != nil && (*s == "yes" || *s == "no") }

func opposite(outcome string) string {
	if outcome == "yes" {
		return "no"
	}
	return "yes"
}

func decode(r *http.Request, into any) error {
	if err := json.UnmarshalRead(r.Body, into); err != nil {
		return errBadRequest
	}
	return nil
}

func writeError(w http.ResponseWriter, err error) {
	known, ok := errors.AsType[*apiError](err)
	if !ok {
		log.Print(err)
		known = &apiError{500, "internal"}
	}
	writeJSON(w, known.status, struct {
		Error string `json:"error"`
	}{known.code})
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	encoded, err := json.Marshal(body)
	if err != nil {
		log.Print(err)
		status, encoded = 500, []byte(`{"error":"internal"}`)
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(encoded)
}
