(* Pure rules of the market. No I/O; see spec/SPEC.md. *)

type outcome = Yes | No

let string_of_outcome = function Yes -> "yes" | No -> "no"
let outcome_of_string = function "yes" -> Some Yes | "no" -> Some No | _ -> None
let opposite = function Yes -> No | No -> Yes

type maker = { order_id : int; user_id : int; price : int; remaining : int }
type fill = { maker : maker; qty : int; taker_price : int }
type matched = { fills : fill list; remaining : int; spent : int }

(** Expects [makers] to be the crossing orders, best first. *)
let match_order ~price ~qty makers =
  let rec go fills remaining spent = function
    | (maker : maker) :: makers when remaining > 0 ->
        let qty = Int.min remaining maker.remaining and taker_price = 100 - maker.price in
        go ({ maker; qty; taker_price } :: fills) (remaining - qty) (spent + (qty * taker_price)) makers
    | _ -> { fills = List.rev fills; remaining; spent = spent + (remaining * price) }
  in
  go [] qty 0 makers

type trade = { yes_price : int; qty : int; maker_id : int; taker_id : int; taker_outcome : outcome; t : int }
type candle = { t : int; o : int; h : int; l : int; c : int; v : int }
type trader = { user_id : int; volume : int; pnl : int }

type analytics = {
  trades : int;
  last_price : int option;
  vwap_milli : int;
  candles : candle list;
  top_traders : trader list;
}

(** Adds a trade to the candles, latest first. *)
let add_to_candles bucket candles { yes_price = p; qty; t; _ } =
  let t = t - (t mod bucket) in
  match candles with
  | latest :: earlier when latest.t = t ->
      { latest with h = Int.max latest.h p; l = Int.min latest.l p; c = p; v = latest.v + qty } :: earlier
  | _ -> { t; o = p; h = p; l = p; c = p; v = qty } :: candles

let rank_traders last trades =
  let traders = Hashtbl.create 64 in
  let add user_id qty pnl =
    let before = Option.value (Hashtbl.find_opt traders user_id) ~default:{ user_id; volume = 0; pnl = 0 } in
    Hashtbl.replace traders user_id { user_id; volume = before.volume + qty; pnl = before.pnl + pnl }
  in
  let add_trade { yes_price; qty; maker_id; taker_id; taker_outcome; _ } =
    let yes_pnl = (last - yes_price) * qty in
    let taker_pnl = match taker_outcome with Yes -> yes_pnl | No -> -yes_pnl in
    add taker_id qty taker_pnl;
    add maker_id qty (-taker_pnl)
  in
  List.iter add_trade trades;
  let by_volume a b =
    match Int.compare b.volume a.volume with 0 -> Int.compare a.user_id b.user_id | order -> order
  in
  Hashtbl.to_seq_values traders |> List.of_seq |> List.sort by_volume

(** Expects [latest_first] in that order. *)
let analyse ~bucket latest_first =
  match latest_first with
  | [] -> { trades = 0; last_price = None; vwap_milli = 0; candles = []; top_traders = [] }
  | { yes_price = last; _ } :: _ ->
      let trades = List.rev latest_first in
      let notional = List.fold_left (fun sum { yes_price; qty; _ } -> sum + (yes_price * qty)) 0 trades in
      let volume = List.fold_left (fun sum ({ qty; _ } : trade) -> sum + qty) 0 trades in
      {
        trades = List.length trades;
        last_price = Some last;
        vwap_milli = 1000 * notional / volume;
        candles = List.rev (List.fold_left (add_to_candles bucket) [] trades);
        top_traders = List.take 10 (rank_traders last trades);
      }

type simulation = { yes : int; no : int; undecided : int; mean_milli : int; percentiles : int list }

let xorshift32 s =
  let s = s lxor (s lsl 13) land 0xffffffff in
  let s = s lxor (s lsr 17) in
  s lxor (s lsl 5) land 0xffffffff

let percentile histogram rank =
  let rec go bucket seen =
    let seen = seen + histogram.(bucket) in
    if seen >= rank then bucket else go (bucket + 1) seen
  in
  go 0 0

let simulate ~start ~paths ~steps ~seed =
  let histogram = Array.make 101 0 in
  let s = ref (match seed lxor 0x9e3779b9 with 0 -> 1 | s -> s) in
  let yes = ref 0 and no = ref 0 in
  for _ = 1 to paths do
    let p = ref (float start) and left = ref steps in
    while !left > 0 && !p > 0. && !p < 100. do
      s := xorshift32 !s;
      let step = ((float !s /. 4294967296.) -. 0.5) *. 8. in
      p := !p +. step;
      decr left
    done;
    if !p <= 0. then incr no else if !p >= 100. then incr yes;
    let bucket = int_of_float (Float.max 0. (Float.min 100. !p)) in
    histogram.(bucket) <- histogram.(bucket) + 1
  done;
  let sum = ref 0 in
  Array.iteri (fun bucket count -> sum := !sum + (bucket * count)) histogram;
  {
    yes = !yes;
    no = !no;
    undecided = paths - !yes - !no;
    mean_milli = 1000 * !sum / paths;
    percentiles = List.map (fun q -> percentile histogram (((paths * q) + 99) / 100)) [ 5; 25; 50; 75; 95 ];
  }

module Users = Map.Make (Int)

(** What each user is owed, by user id, without those who are owed nothing. *)
let payouts amounts =
  let add owed (user_id, amount) = Users.update user_id (fun sum -> Some (Option.value sum ~default:0 + amount)) owed in
  List.fold_left add Users.empty amounts |> Users.filter (fun _ amount -> amount > 0) |> Users.bindings
