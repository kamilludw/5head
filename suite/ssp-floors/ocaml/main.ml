module Table = Hashtbl.Make (String)

let days = 28
let auctions_per_day = 10_000
let blocks = 6
let levels = 4

type auction = {
  country : string;
  venue : string;
  block : int;
  floor_cents : int;
  highest : int;  (** 0 if nobody bid *)
  second : int;  (** 0 if fewer than two bid *)
}

(** The bids of a segment. *)
type segment = { mutable auctions : int; mutable highest : int list; mutable second : int list }

type floor = { auctions : int; cents : int; expected : float }

(* --- Learning *)

(** The segments of an auction, from fine to coarse. *)
let keys_of { country; venue; block; _ } =
  [ String.concat "|" [ country; venue; string_of_int block ]; String.concat "|" [ country; venue ]; country; "all" ]

let segment_of segments key =
  match Table.find_opt segments key with
  | Some segment -> segment
  | None ->
      let segment = { auctions = 0; highest = []; second = [] } in
      Table.replace segments key segment;
      segment

let group_by_segment history =
  let segments = Table.create 1024 in
  let add (auction : auction) key =
    let segment = segment_of segments key in
    segment.auctions <- segment.auctions + 1;
    segment.highest <- auction.highest :: segment.highest;
    segment.second <- auction.second :: segment.second
  in
  let add_auction (auction : auction) = if auction.highest > 0 then List.iter (add auction) (keys_of auction) in
  List.iter (List.iter add_auction) history;
  segments

(** The floor that would have earned the most. *)
let best_floor ({ auctions; highest; second } : segment) =
  let sort_down = List.sort (fun a b -> Int.compare b a) in
  (* [sold] auctions reach the floor; the second bid pays in [paid_second] of them, [second_sum] in all. *)
  let rec sweep highest second ~sold ~paid_second ~second_sum ~best ~cents =
    match (highest, second) with
    | [], _ -> { auctions; cents; expected = Float.of_int best /. Float.of_int auctions }
    | floor :: _, bid :: second when bid >= floor ->
        sweep highest second ~sold ~paid_second:(paid_second + 1) ~second_sum:(second_sum + bid) ~best ~cents
    | floor :: highest, _ ->
        let sold = sold + 1 in
        (* Among equal bids only the last counts every sale; those before it come out lower and do no harm. *)
        let revenue = second_sum + (floor * (sold - paid_second)) in
        if revenue >= best then sweep highest second ~sold ~paid_second ~second_sum ~best:revenue ~cents:floor
        else sweep highest second ~sold ~paid_second ~second_sum ~best ~cents
  in
  sweep (sort_down highest) (sort_down second) ~sold:0 ~paid_second:0 ~second_sum:0 ~best:0 ~cents:0

let learn segments least =
  let floors = Table.create 1024 in
  Table.iter
    (fun key (segment : segment) -> if segment.auctions >= least then Table.replace floors key (best_floor segment))
    segments;
  floors

(* --- Replaying *)

type takings = { mutable sold : int; mutable cents : int }

type replay = {
  mutable auctions : int;
  learnt : takings;
  old : takings;
  from_level : int array;  (** how many auctions got their floor from the n-th of their segments *)
}

let sell takings (auction : auction) floor_cents =
  if auction.highest >= floor_cents then (
    takings.sold <- takings.sold + 1;
    takings.cents <- takings.cents + Int.max auction.second floor_cents)

(** By country. *)
let replay auctions floors =
  let replays = Table.create 16 in
  Array.iter
    (fun country ->
      let nothing () = { sold = 0; cents = 0 } in
      Table.replace replays country
        { auctions = 0; learnt = nothing (); old = nothing (); from_level = Array.make levels 0 })
    Pool.countries;
  let find_floor level key = Option.map (fun (floor : floor) -> (level, floor.cents)) (Table.find_opt floors key) in
  let add (auction : auction) =
    let country = Table.find replays auction.country in
    let floor_cents =
      match List.find_mapi find_floor (keys_of auction) with
      | None -> auction.floor_cents
      | Some (level, cents) ->
          country.from_level.(level) <- country.from_level.(level) + 1;
          cents
    in
    country.auctions <- country.auctions + 1;
    sell country.learnt auction floor_cents;
    sell country.old auction auction.floor_cents
  in
  List.iter add auctions;
  replays

(* --- Setup *)

type market = { country_worth : float array; venue_worth : float array; block_worth : float array }

let draw_market rng =
  let country_worth = Array.map (fun _ -> Float.of_int (80 + Rng.below rng 240)) Pool.countries in
  let venue_worth = Array.map (fun _ -> 0.5 +. Rng.float rng) Pool.venues in
  let block_worth =
    Array.init blocks (fun _ ->
        let extra = Rng.float rng *. 0.8 in
        0.6 +. extra)
  in
  { country_worth; venue_worth; block_worth }

let draw_bid rng worth =
  let a = Rng.float rng in
  let b = Rng.float rng in
  let c = Rng.float rng in
  let d = Rng.float rng in
  let z = (a +. b +. c +. d -. 2.) *. 0.9 in
  Float.to_int (Float.floor (worth *. Maths.exp z))

let draw_auction rng market day =
  let draw_skewed n =
    let u = Rng.float rng in
    Float.to_int (u *. u *. Float.of_int n)
  in
  let country = draw_skewed (Array.length Pool.countries) in
  let venue = draw_skewed (Array.length Pool.venues) in
  let block = Rng.below rng blocks in
  let floor_cents = 30 + Rng.below rng 100 in
  let growth = 0.01 *. Float.of_int day in
  let worth = market.country_worth.(country) *. market.venue_worth.(venue) *. market.block_worth.(block) *. (1. +. growth) in
  let rec draw_bids bidders highest second =
    if bidders = 0 then { country = Pool.countries.(country); venue = Pool.venues.(venue); block; floor_cents; highest; second }
    else
      let bid = draw_bid rng worth in
      if bid > highest then draw_bids (bidders - 1) bid highest else draw_bids (bidders - 1) highest (Int.max second bid)
  in
  draw_bids (Rng.below rng 7) 0 0

let hash_floors hash floors =
  Hash.add hash (Table.length floors);
  List.of_seq (Table.to_seq floors)
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  |> List.iter (fun (key, { auctions; cents; expected }) ->
         Hash.add_string hash key;
         Hash.add hash auctions;
         Hash.add hash cents;
         Hash.add_float hash expected)

let hash_replay hash { auctions; learnt; old; from_level } =
  List.iter (Hash.add hash) [ auctions; learnt.sold; learnt.cents; old.sold; old.cents ];
  Array.iter (Hash.add hash) from_level;
  Hash.add_float hash (if old.cents = 0 then 0. else (Float.of_int learnt.cents /. Float.of_int old.cents) -. 1.)

let () =
  let rng = Rng.create 91 in
  let market = draw_market rng in
  let history = Array.init days (fun day -> List.init auctions_per_day (fun _ -> draw_auction rng market day)) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let day = 14 + Rng.below rng 14 in
      let learning_days = 7 + Rng.below rng 8 in
      let least = 60 + Rng.below rng 240 in
      let segments = group_by_segment (Array.to_list (Array.sub history (day - learning_days) learning_days)) in
      let floors = learn segments least in
      let hash = Hash.create () in
      Hash.add hash (Table.length segments);
      hash_floors hash floors;
      let replays = replay history.(day) floors in
      Array.iter (fun country -> hash_replay hash (Table.find replays country)) Pool.countries;
      Hash.value hash)
