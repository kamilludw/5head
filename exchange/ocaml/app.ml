open Http

type t = { db : Database.connection Eio.Stream.t; secret : string }

let new_user_balance = 1_000_000

(* JSON *)

let or_null to_json = Option.fold ~none:`Null ~some:to_json
let int n = `Int n
let outcome side = `String (Rules.string_of_outcome side)

let market_fields (m : Database.market) =
  [
    ("id", `Int m.id);
    ("slug", `String m.slug);
    ("question", `String m.question);
    ("category", `String m.category);
    ("status", `String m.status);
    ("outcome", or_null outcome m.outcome);
    ("lastPrice", or_null int m.last_price);
    ("volume", `Int m.volume);
  ]

let json_of_order (o : Database.order) =
  `Assoc
    [
      ("id", `Int o.id);
      ("marketId", `Int o.market_id);
      ("outcome", outcome o.outcome);
      ("price", `Int o.price);
      ("qty", `Int o.qty);
      ("remaining", `Int o.remaining);
      ("status", `String o.status);
    ]

(* Shared by the handlers *)

let authenticate app request =
  match Option.bind (header request "authorization") (Auth.verify ~secret:app.secret) with
  | Some user_id -> user_id
  | None -> reject Unauthorized

let or_reject error = function Some value -> value | None -> reject error
let find_market db id = Database.find_market db id |> or_reject Not_found

let lock_open_market db id =
  if not (String.equal (Database.lock_market db id |> or_reject Not_found) "open") then reject Market_closed

(* Users *)

let create_user app request =
  let name = string_field (read_json request) "name" in
  let is_allowed = function 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false in
  if String.length name < 1 || String.length name > 40 || not (String.for_all is_allowed name) then reject Bad_request;
  let id = Database.use app.db (fun db -> Database.insert_user db (name, new_user_balance)) |> or_reject Name_taken in
  let token = Auth.sign ~secret:app.secret id in
  Json
    ( `Created,
      `Assoc [ ("id", `Int id); ("name", `String name); ("balance", `Int new_user_balance); ("token", `String token) ] )

let portfolio app request =
  let user_id = authenticate app request in
  let balance, positions, orders =
    Database.use app.db @@ fun db ->
    let balance = Database.find_balance db user_id |> or_reject Unauthorized in
    let positions = Database.positions db user_id in
    (balance, positions, Database.open_orders db user_id)
  in
  let value (_, _, yes, no, last_price) =
    let last = Option.value last_price ~default:50 in
    (yes * last) + (no * (100 - last))
  in
  let sum = List.fold_left ( + ) 0 in
  let escrow = sum (List.map (fun (_, _, _, price, remaining) -> price * remaining) orders) in
  let json_of_position ((market_id, slug, yes, no, _) as position) =
    `Assoc
      [
        ("marketId", `Int market_id);
        ("slug", `String slug);
        ("yes", `Int yes);
        ("no", `Int no);
        ("value", `Int (value position));
      ]
  in
  let json_of_open_order (id, market_id, side, price, remaining) =
    `Assoc
      [
        ("id", `Int id);
        ("marketId", `Int market_id);
        ("outcome", outcome side);
        ("price", `Int price);
        ("remaining", `Int remaining);
      ]
  in
  Json
    ( `OK,
      `Assoc
        [
          ("balance", `Int balance);
          ("equity", `Int (balance + sum (List.map value positions) + escrow));
          ("positions", `List (List.map json_of_position positions));
          ("openOrders", `List (List.map json_of_open_order orders));
        ] )

(* Markets *)

let list_markets app request =
  let status = query request "status" in
  (match status with None | Some ("open" | "resolved") -> () | Some _ -> reject Bad_request);
  let after = query_int request "after" ~default:0 ~min:0 ~max:999_999_999 in
  let limit = query_int request "limit" ~default:20 ~min:1 ~max:100 in
  let markets = Database.use app.db (fun db -> Database.list_markets db (after, status, query request "category", limit)) in
  let next = if List.length markets = limit then `Int (List.nth markets (limit - 1)).id else `Null in
  let markets = List.map (fun market -> `Assoc (market_fields market)) markets in
  Json (`OK, `Assoc [ ("markets", `List markets); ("next", next) ])

let get_market app id =
  let id = path_id id in
  let market, levels =
    Database.use app.db @@ fun db ->
    let market = find_market db id in
    (market, Database.book db id)
  in
  let yes, no = List.partition (fun (side, _, _) -> match side with Rules.Yes -> true | No -> false) levels in
  let json_of_level (_, price, qty) = `Assoc [ ("price", `Int price); ("qty", `Int qty) ] in
  let best levels = `List (List.map json_of_level (List.take 10 levels)) in
  Json (`OK, `Assoc (market_fields market @ [ ("book", `Assoc [ ("yes", best yes); ("no", best no) ]) ]))

let analytics app request id =
  let id = path_id id in
  let bucket = query_int request "bucket" ~default:3600 ~min:1 ~max:86_400 in
  let trades =
    Database.use app.db @@ fun db ->
    let _ : Database.market = find_market db id in
    Database.latest_trades db id
  in
  let { Rules.trades; last_price; vwap_milli; candles; top_traders } = Rules.analyse ~bucket trades in
  let json_of_candle { Rules.t; o; h; l; c; v } =
    `Assoc [ ("t", `Int t); ("o", `Int o); ("h", `Int h); ("l", `Int l); ("c", `Int c); ("v", `Int v) ]
  in
  let json_of_trader { Rules.user_id; volume; pnl } =
    `Assoc [ ("userId", `Int user_id); ("volume", `Int volume); ("pnl", `Int pnl) ]
  in
  Json
    ( `OK,
      `Assoc
        [
          ("trades", `Int trades);
          ("lastPrice", or_null int last_price);
          ("vwapMilli", `Int vwap_milli);
          ("candles", `List (List.map json_of_candle candles));
          ("topTraders", `List (List.map json_of_trader top_traders));
        ] )

let simulate app request id =
  let id = path_id id in
  let body = read_json request in
  let paths = int_field body "paths" ~min:1 ~max:100_000 in
  let steps = int_field body "steps" ~min:1 ~max:1000 in
  let seed = int_field body "seed" ~min:0 ~max:0xffffffff in
  let market = Database.use app.db (fun db -> find_market db id) in
  let start = Option.value market.last_price ~default:50 in
  let { Rules.yes; no; undecided; mean_milli; percentiles } = Rules.simulate ~start ~paths ~steps ~seed in
  Json
    ( `OK,
      `Assoc
        [
          ("paths", `Int paths);
          ("steps", `Int steps);
          ("yes", `Int yes);
          ("no", `Int no);
          ("undecided", `Int undecided);
          ("meanMilli", `Int mean_milli);
          ("percentiles", `List (List.map int percentiles));
        ] )

let export_trades app id =
  let id = path_id id in
  let _ : Database.market = Database.use app.db (fun db -> find_market db id) in
  Csv
    (fun send ->
      send "id,yes_price,qty,maker_id,taker_id,ts\n";
      let rec send_after last =
        let batch = Database.use app.db (fun db -> Database.trade_batch db (id, last)) in
        let chunk = Buffer.create 32_768 in
        let add _ (id, price, qty, maker_id, taker_id, t) =
          Printf.bprintf chunk "%d,%d,%d,%d,%d,%d\n" id price qty maker_id taker_id t;
          id
        in
        let last = List.fold_left add last batch in
        send (Buffer.contents chunk);
        if List.length batch = 1000 then send_after last
      in
      send_after 0)

(* Trading *)

(** Returns the ids of the trades. *)
let record_fills db ~market_id ~order_id ~user_id ~side fills =
  let of_fills field = List.map field fills in
  let maker_orders = of_fills (fun (fill : Rules.fill) -> fill.maker.order_id) in
  let maker_ids = of_fills (fun fill -> fill.maker.user_id) in
  let quantities = of_fills (fun fill -> fill.qty) in
  let yes_prices = of_fills (fun fill -> match side with Rules.Yes -> fill.taker_price | No -> fill.maker.price) in
  let maker_sides = of_fills (fun _ -> Rules.opposite side) in
  let filled = List.fold_left ( + ) 0 quantities in
  Database.fill_makers db (maker_orders, quantities);
  let trade_ids =
    Database.insert_trades db (market_id, order_id, user_id, side, maker_orders, maker_ids, yes_prices, quantities)
  in
  Database.add_positions db (market_id, maker_ids @ [ user_id ], maker_sides @ [ side ], quantities @ [ filled ]);
  Database.record_trading db (market_id, List.nth yes_prices (List.length fills - 1), filled);
  trade_ids

let place_order app request id =
  let user_id = authenticate app request in
  let market_id = path_id id in
  let body = read_json request in
  let side = outcome_field body "outcome" in
  let price = int_field body "price" ~min:1 ~max:99 in
  let qty = int_field body "qty" ~min:1 ~max:10_000 in
  Database.transaction app.db @@ fun db ->
  lock_open_market db market_id;
  let balance = Database.lock_user db user_id |> or_reject Unauthorized in
  if price * qty > balance then reject Insufficient_funds;
  (* Every maker has at least 1 remaining, so [qty] makers always suffice. *)
  let makers = Database.find_makers db (market_id, Rules.opposite side, 100 - price, user_id, qty) in
  let { Rules.fills; remaining; spent } = Rules.match_order ~price ~qty makers in
  let status = if remaining = 0 then "filled" else "open" in
  let id = Database.insert_order db (market_id, user_id, side, price, qty, remaining, status) in
  let trade_ids =
    match fills with [] -> [] | _ -> record_fills db ~market_id ~order_id:id ~user_id ~side fills
  in
  let json_of_fill trade_id (fill : Rules.fill) =
    `Assoc [ ("tradeId", `Int trade_id); ("price", `Int fill.taker_price); ("qty", `Int fill.qty) ]
  in
  Json
    ( `Created,
      `Assoc
        [
          ("order", json_of_order { id; market_id; outcome = side; price; qty; remaining; status });
          ("fills", `List (List.map2 json_of_fill trade_ids fills));
          ("balance", `Int (Database.credit db (user_id, -spent)));
        ] )

let cancel_order app request id =
  let user_id = authenticate app request in
  let order_id = path_id id in
  Database.transaction app.db @@ fun db ->
  let market_id, owner_id = Database.find_order db order_id |> or_reject Not_found in
  if owner_id <> user_id then reject Forbidden;
  let _ : string option = Database.lock_market db market_id in
  let order = Database.cancel_order db order_id |> or_reject Order_not_open in
  let balance = Database.credit db (user_id, order.price * order.remaining) in
  Json (`OK, `Assoc [ ("order", json_of_order order); ("balance", `Int balance) ])

let resolve_market app request id =
  if authenticate app request <> 0 then reject Forbidden;
  let id = path_id id in
  let side = outcome_field (read_json request) "outcome" in
  Database.transaction app.db @@ fun db ->
  lock_open_market db id;
  let refunds = Database.cancel_open_orders db id in
  let positions = Database.delete_positions db id in
  let winnings = List.map (fun (user_id, yes, no) -> (user_id, 100 * match side with Yes -> yes | No -> no)) positions in
  let user_ids, amounts = List.split (Rules.payouts (refunds @ winnings)) in
  let _ : int list = Database.lock_users db user_ids in
  Database.pay_users db (user_ids, amounts);
  let market = Database.resolve_market db (id, side) in
  Json
    ( `OK,
      `Assoc
        [
          ("market", `Assoc (market_fields market));
          ("paidUsers", `Int (List.length user_ids));
          ("paidTotal", `Int (List.fold_left ( + ) 0 amounts));
        ] )

let handle app request =
  match (request.meth, request.path) with
  | `GET, [ "healthz" ] -> Json (`OK, `Assoc [ ("ok", `Bool true) ])
  | `POST, [ "users" ] -> create_user app request
  | `GET, [ "markets" ] -> list_markets app request
  | `GET, [ "markets"; id ] -> get_market app id
  | `POST, [ "markets"; id; "orders" ] -> place_order app request id
  | `DELETE, [ "orders"; id ] -> cancel_order app request id
  | `GET, [ "me"; "portfolio" ] -> portfolio app request
  | `GET, [ "markets"; id; "analytics" ] -> analytics app request id
  | `POST, [ "markets"; id; "simulate" ] -> simulate app request id
  | `POST, [ "markets"; id; "resolve" ] -> resolve_market app request id
  | `GET, [ "markets"; id; "trades.csv" ] -> export_trades app id
  | _ -> reject Not_found
