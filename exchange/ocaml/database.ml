(* The pool and every statement. *)

open Eio.Std
open Caqti.Templater

type connection = (module Caqti_eio.CONNECTION)

type market = {
  id : int;
  slug : string;
  question : string;
  category : string;
  status : string;
  outcome : Rules.outcome option;
  last_price : int option;
  volume : int;
}

type order = {
  id : int;
  market_id : int;
  outcome : Rules.outcome;
  price : int;
  qty : int;
  remaining : int;
  status : string;
}

(** Caqti's own pool belongs to one domain, but its connections may move. All are opened at the start, by [sw]'s domain. *)
let connect ~sw stdenv url size =
  let pool = Eio.Stream.create size in
  Fiber.fork ~sw (fun () ->
      for _ = 1 to size do
        Eio.Stream.add pool (Caqti_eio.or_fail (Caqti_eio_unix.connect ~sw ~stdenv url))
      done);
  pool

let use pool action =
  let connection = Eio.Stream.take pool in
  Fun.protect ~finally:(fun () -> Eio.Stream.add pool connection) (fun () -> action connection)

(** Rolls back if [action] raises. *)
let transaction pool action =
  use pool @@ fun ((module Db : Caqti_eio.CONNECTION) as connection) ->
  Caqti_eio.or_fail (Db.with_transaction (fun () -> Ok (action connection)))

let exec request (module Db : Caqti_eio.CONNECTION) parameters = Caqti_eio.or_fail (Db.exec request parameters)
let find request (module Db : Caqti_eio.CONNECTION) parameters = Caqti_eio.or_fail (Db.find request parameters)
let find_opt request (module Db : Caqti_eio.CONNECTION) parameters = Caqti_eio.or_fail (Db.find_opt request parameters)
let list request (module Db : Caqti_eio.CONNECTION) parameters = Caqti_eio.or_fail (Db.collect_list request parameters)

module T = struct
  include T
  open Caqti.Template.Row_type

  let outcome =
    let decode text = Option.to_result (Rules.outcome_of_string text) ~none:("no outcome: " ^ text) in
    custom ~encode:(fun outcome -> Ok (Rules.string_of_outcome outcome)) ~decode string

  (** Caqti has no arrays, so they go as text in Postgres' notation. *)
  let array to_string =
    let encode items = Ok ("{" ^ String.concat "," (List.map to_string items) ^ "}") in
    custom ~encode ~decode:(fun _ -> Error "arrays are only sent") string

  let ints = array string_of_int
  let outcomes = array Rules.string_of_outcome

  (** A record that is only read. *)
  let row of_columns columns =
    custom ~encode:(fun _ -> Error "rows are only read") ~decode:(fun values -> Ok (of_columns values)) columns

  let market =
    t8 int string string string string (option outcome) (option int) int
    |> row (fun (id, slug, question, category, status, outcome, last_price, volume) ->
           { id; slug; question; category; status; outcome; last_price; volume })

  let order =
    t7 int int outcome int int int string
    |> row (fun (id, market_id, outcome, price, qty, remaining, status) ->
           { id; market_id; outcome; price; qty; remaining; status })

  let maker =
    t4 int int int int |> row (fun (order_id, user_id, price, remaining) -> { Rules.order_id; user_id; price; remaining })

  let trade =
    t6 int int int int outcome int
    |> row (fun (yes_price, qty, maker_id, taker_id, taker_outcome, t) ->
           { Rules.yes_price; qty; maker_id; taker_id; taker_outcome; t })
end

let market_columns = "id, slug, question, category, status, outcome, last_price, volume"

let insert_user =
  find_opt
    (static
       T.(t2 string int -->? int)
       "INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id")

let list_markets =
  list
    (static
       T.(t4 int (option string) (option string) int -->* market)
       ("SELECT " ^ market_columns
      ^ " FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4"))

let find_market = find_opt (static T.(int -->? market) ("SELECT " ^ market_columns ^ " FROM markets WHERE id = $1"))

(** The outcome, price and quantity of every price level, highest price first. *)
let book =
  list
    (static
       T.(int -->* t3 outcome int int)
       "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC")

(** Returns the market's status. *)
let lock_market = find_opt (static T.(int -->? string) "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE")

(** Returns the user's balance. *)
let lock_user = find_opt (static T.(int -->? int) "SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE")

let find_makers =
  list
    (static
       T.(t5 int outcome int int int -->* maker)
       "SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5")

let insert_order =
  find
    (static
       T.(t7 int int outcome int int int string -->! int)
       "INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id")

let fill_makers =
  exec
    (static
       T.(t2 ints ints -->. unit)
       "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id")

let insert_trades =
  list
    (static
       T.(t8 int int int outcome ints ints ints ints -->* int)
       "INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id")

let add_positions =
  exec
    (static
       T.(t4 int ints outcomes ints -->. unit)
       "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty")

(** Takes the market, its new last price and the filled quantity. *)
let record_trading =
  exec
    (static T.(t3 int int int -->. unit) "UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1")

(** Returns the new balance. *)
let credit =
  find
    (static T.(t2 int int -->! int) "UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance")

(** Returns the order's market and owner. *)
let find_order = find_opt (static T.(int -->? t2 int int) "SELECT market_id, user_id FROM orders WHERE id = $1")

let cancel_order =
  find_opt
    (static
       T.(int -->? order)
       "UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status")

let find_balance = find_opt (static T.(int -->? int) "SELECT balance FROM users WHERE id = $1")

let positions =
  list
    (static
       T.(int -->* t5 int string int int (option int))
       "SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id")

let open_orders =
  list
    (static
       T.(int -->* t5 int int outcome int int)
       "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC")

(** Latest first. *)
let latest_trades =
  list
    (static
       T.(int -->* trade)
       "SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000")

(** Takes the market and the last id of the batch before. *)
let trade_batch =
  list
    (static
       T.(t2 int int -->* t6 int int int int int int)
       "SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000")

(** Returns each order's user and escrow. *)
let cancel_open_orders =
  list
    (static
       T.(int -->* t2 int int)
       "UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount")

let delete_positions =
  list
    (static
       T.(int -->* t3 int int int)
       "DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty")

let lock_users =
  list
    (static T.(ints -->* int) "SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE")

let pay_users =
  exec
    (static
       T.(t2 ints ints -->. unit)
       "UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id")

let resolve_market =
  find
    (static
       T.(t2 int outcome -->! market)
       ("UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING " ^ market_columns))
