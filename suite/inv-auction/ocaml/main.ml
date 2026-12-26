(** A hash table that can make the entry it is asked for. *)
module Keyed (Key : Hashtbl.HashedType) = struct
  include Hashtbl.Make (Key)

  let find_or_add table key make =
    match find_opt table key with
    | Some value -> value
    | None ->
        let value = make () in
        replace table key value;
        value
end

module By_name = Keyed (String)
module By_id = Keyed (Int)

let requests_per_day = 60_000
let seconds_per_day = 86_400
let pacing_interval = 900

(** A pacing rate is out of this many. *)
let full_rate = 1000

(** How many plays on a screen keep a competitor away. *)
let separation = 3

(** A screen with what to expect in each hour of the week. *)
type site = { screen : Pool.screen; hourly : int array }

type request = { second : int; hour : int; screen : Pool.screen; audience : int }

(* --- Campaigns *)

type rule =
  | All_of of rule list
  | Any_of of rule list
  | Not of rule
  | Has_tag of string
  | Hours of { from : int; until : int }  (** may run past midnight *)
  | Portrait
  | Min_audience of int

let rec matches request = function
  | All_of rules -> List.for_all (matches request) rules
  | Any_of rules -> List.exists (matches request) rules
  | Not rule -> not (matches request rule)
  | Has_tag tag -> List.exists (String.equal tag) request.screen.tags
  | Hours { from; until } when from < until -> request.hour >= from && request.hour < until
  | Hours { from; until } -> request.hour >= from || request.hour < until
  | Portrait -> request.screen.height > request.screen.width
  | Min_audience audience -> request.audience >= audience

let draw_tag rng = Has_tag Pool.tags.(Rng.below rng 32)

let draw_rule rng =
  let maybe one_in draw = if Rng.below rng one_in = 0 then [ draw () ] else [] in
  let hours =
    maybe 2 (fun () ->
        let from = Rng.below rng 24 in
        Hours { from; until = (from + 6 + Rng.below rng 12) mod 24 })
  in
  let any_tag =
    maybe 3 (fun () ->
        let count = 4 + Rng.below rng 8 in
        Any_of (List.init count (fun _ -> draw_tag rng)))
  in
  let not_tag = maybe 3 (fun () -> Not (draw_tag rng)) in
  let portrait = maybe 4 (fun () -> Portrait) in
  let audience = maybe 3 (fun () -> Min_audience (Rng.below rng 12)) in
  All_of (hours @ any_tag @ not_tag @ portrait @ audience)

type campaign = {
  id : int;
  advertiser : int;
  category : int;
  bid_cents : int;
  peak_boost : int;  (** per cent added to the bid in peak hours *)
  budget : int;
  cap_per_screen : int;  (** plays a day *)
  weekdays : int;  (** bit [d] is set if the campaign runs on weekday [d] *)
  countries : string list;
  venues : string list;
  rule : rule;
}

let draw_campaign rng id =
  let draw_some one_in names = List.filter (fun _ -> Rng.below rng one_in = 0) (Array.to_list names) in
  let advertiser = 1 + Rng.below rng 120 in
  let bid_cents = 200 + Rng.below rng 2300 in
  let peak_boost = Rng.below rng 50 in
  let budget = (20 + Rng.below rng 200) * 50_000 in
  let cap_per_screen = 1 + Rng.below rng 6 in
  let weekdays = 1 + Rng.below rng 127 in
  let countries = draw_some 4 Pool.countries in
  let venues = draw_some 3 Pool.venues in
  let rule = draw_rule rng in
  {
    id;
    advertiser;
    category = advertiser mod 24;
    bid_cents;
    peak_boost;
    budget;
    cap_per_screen;
    weekdays;
    countries;
    venues;
    rule;
  }

let is_peak = function 7 | 8 | 16 | 17 | 18 -> true | _ -> false

let bid_at campaign hour =
  if is_peak hour then campaign.bid_cents * (100 + campaign.peak_boost) / 100 else campaign.bid_cents

(* --- The state of the day *)

type rejection = Blocked | Targeting | Floor | Budget | Pacing | Frequency | Separation

let position = function
  | Blocked -> 0
  | Targeting -> 1
  | Floor -> 2
  | Budget -> 3
  | Pacing -> 4
  | Frequency -> 5
  | Separation -> 6

type play = { hour : int; screen : Pool.screen; campaign : campaign; audience : int; cost : int }

(** One campaign's day. *)
type flight = {
  campaign : campaign;
  mutable rate : int;
  mutable plays : int;
  mutable audience : int;
  mutable spent : int;
  rejections : int array;
}

let make_flight campaign =
  { campaign; rate = full_rate; plays = 0; audience = 0; spent = 0; rejections = Array.make (position Separation + 1) 0 }

(** What has played on one screen today. *)
type history = {
  plays_by_campaign : int By_id.t;
  mutable recent : campaign list;  (** latest first *)
}

let plays_of history campaign = Option.value (By_id.find_opt history.plays_by_campaign campaign.id) ~default:0

let is_separate history campaign =
  match history.recent with
  | [] -> true
  | latest :: earlier ->
      latest.category <> campaign.category
      && List.for_all
           (fun played -> played.category <> campaign.category || played.advertiser = campaign.advertiser)
           earlier

let record flight history (play : play) =
  flight.plays <- flight.plays + 1;
  flight.audience <- flight.audience + play.audience;
  flight.spent <- flight.spent + play.cost;
  By_id.replace history.plays_by_campaign play.campaign.id (plays_of history play.campaign + 1);
  history.recent <- List.take separation (play.campaign :: history.recent)

(** The flights that run on the weekday, in id order, by country and then venue. *)
let index_flights flights weekday =
  let by_country = By_name.create 16 in
  let add flight =
    let add_to country venue =
      let by_venue = By_name.find_or_add by_country country (fun () -> By_name.create 16) in
      By_name.replace by_venue venue (flight :: Option.value (By_name.find_opt by_venue venue) ~default:[])
    in
    if (flight.campaign.weekdays lsr weekday) land 1 = 1 then
      List.iter (fun country -> List.iter (add_to country) flight.campaign.venues) flight.campaign.countries
  in
  List.iter add (List.rev flights);
  by_country

(** Holds back campaigns that spend faster than the day passes. *)
type pacer = { rng : Rng.t; mutable next_review : int }

let rec review pacer second flights =
  if second >= pacer.next_review then (
    List.iter
      (fun flight ->
        let is_ahead = flight.spent * seconds_per_day > flight.campaign.budget * pacer.next_review in
        flight.rate <-
          (if is_ahead then Int.max (flight.rate * 8 / 10) 10 else Int.min ((flight.rate * 11 / 10) + 1) full_rate))
      flights;
    pacer.next_review <- pacer.next_review + pacing_interval;
    review pacer second flights)

(* --- Serving *)

type server = {
  flights : flight list;
  index : flight list By_name.t By_name.t;
  pacer : pacer;
  histories : history array;
}

let make_server campaigns sites weekday seed =
  let flights = List.map make_flight campaigns in
  {
    flights;
    index = index_flights flights weekday;
    pacer = { rng = Rng.create seed; next_review = pacing_interval };
    histories = Array.map (fun _ -> { plays_by_campaign = By_id.create 16; recent = [] }) sites;
  }

let find_flights server (screen : Pool.screen) =
  Option.bind (By_name.find_opt server.index screen.country) (fun by_venue -> By_name.find_opt by_venue screen.venue)
  |> Option.value ~default:[]

let find_rejection { campaign; spent; rate; _ } cents request history pacer =
  let ({ screen; audience; _ } : request) = request in
  if (screen.blocked_categories lsr campaign.category) land 1 = 1 then Some Blocked
  else if not (matches request campaign.rule) then Some Targeting
  else if cents < screen.floor_cents then Some Floor
  else if spent + (cents * audience) > campaign.budget then Some Budget
  else if Rng.below pacer.rng full_rate >= rate then Some Pacing
  else if plays_of history campaign >= campaign.cap_per_screen then Some Frequency
  else if not (is_separate history campaign) then Some Separation
  else None

type bid = { flight : flight; cents : int }

(** The winner and the CPM it pays, or [None] without bids. *)
let run_auction bids floor_cents =
  (* Bids come in id order, so the lower id keeps a tie. *)
  let rec go best runner_up_cents = function
    | [] -> Some (best.flight, Int.min best.cents (Int.max floor_cents (runner_up_cents + 1)))
    | bid :: rest when bid.cents > best.cents -> go bid best.cents rest
    | bid :: rest -> go best (Int.max runner_up_cents bid.cents) rest
  in
  match bids with [] -> None | first :: rest -> go first 0 rest

(** Sells one slot. Requests must arrive in order of time. *)
let serve server request =
  let { second; hour; screen; audience } = request in
  let history = server.histories.(screen.id - 1) in
  review server.pacer second server.flights;
  let make_bid flight =
    let cents = bid_at flight.campaign hour in
    match find_rejection flight cents request history server.pacer with
    | None -> Some { flight; cents }
    | Some reason ->
        flight.rejections.(position reason) <- flight.rejections.(position reason) + 1;
        None
  in
  match run_auction (List.filter_map make_bid (find_flights server screen)) screen.floor_cents with
  | None -> None
  | Some (flight, price_cents) ->
      let play = { hour; screen; campaign = flight.campaign; audience; cost = price_cents * audience } in
      record flight history play;
      Some play

(* --- The report *)

type hour_line = { mutable requests : int; mutable plays : int }
type country_line = { mutable plays : int; mutable audience : int; mutable spent : int }
type advertiser_line = { mutable plays : int; mutable spent : int; screens : unit By_id.t }

type report = {
  closed : int;
  unsold : int;
  hours : hour_line array;
  countries : (string * country_line) list;
  advertisers : (int * advertiser_line) list;
  flights : flight list;
}

let summarise log (flights : flight list) (hours : hour_line array) closed =
  let countries = By_name.create 16 in
  let advertisers = By_id.create 128 in
  let add (play : play) =
    let hour = hours.(play.hour) in
    hour.plays <- hour.plays + 1;
    let country : country_line =
      By_name.find_or_add countries play.screen.country (fun () -> { plays = 0; audience = 0; spent = 0 })
    in
    country.plays <- country.plays + 1;
    country.audience <- country.audience + play.audience;
    country.spent <- country.spent + play.cost;
    let advertiser =
      By_id.find_or_add advertisers play.campaign.advertiser (fun () ->
          { plays = 0; spent = 0; screens = By_id.create 64 })
    in
    advertiser.plays <- advertiser.plays + 1;
    advertiser.spent <- advertiser.spent + play.cost;
    By_id.replace advertiser.screens play.screen.id ()
  in
  Dynarray.iter add log;
  let by_spend spent id a b = match Int.compare (spent b) (spent a) with 0 -> Int.compare (id a) (id b) | order -> order in
  {
    closed;
    unsold = requests_per_day - closed - Dynarray.length log;
    hours;
    countries = List.sort (fun (a, _) (b, _) -> String.compare a b) (List.of_seq (By_name.to_seq countries));
    advertisers =
      List.sort (by_spend (fun (_, (line : advertiser_line)) -> line.spent) fst) (List.of_seq (By_id.to_seq advertisers));
    flights = List.sort (by_spend (fun (flight : flight) -> flight.spent) (fun flight -> flight.campaign.id)) flights;
  }

let simulate_day sites campaigns day =
  let weekday = day mod 7 in
  let rng = Rng.create day in
  let server = make_server campaigns sites weekday (day + 1000) in
  let hours : hour_line array = Array.init 24 (fun _ -> { requests = 0; plays = 0 }) in
  let log = Dynarray.create () in
  let closed = ref 0 in
  for n = 0 to requests_per_day - 1 do
    let second = n * seconds_per_day / requests_per_day in
    let hour = second / 3600 in
    let ({ screen; hourly } : site) = sites.(Rng.below rng (Array.length sites)) in
    if hour < screen.open_hour || hour >= screen.close_hour then incr closed
    else (
      hours.(hour).requests <- hours.(hour).requests + 1;
      let audience = 1 + (hourly.((weekday * 24) + hour) / 60) in
      Option.iter (Dynarray.add_last log) (serve server { second; hour; screen; audience }))
  done;
  summarise log server.flights hours !closed

let ratio part whole = if whole = 0 then 0. else Float.of_int part /. Float.of_int whole

let hash_report { closed; unsold; hours; countries; advertisers; flights } =
  let hash = Hash.create () in
  let add = List.iter (Hash.add hash) in
  add [ closed; unsold ];
  Array.iter
    (fun { requests; plays } ->
      add [ requests; plays ];
      Hash.add_float hash (ratio plays requests))
    hours;
  List.iter
    (fun (country, ({ plays; audience; spent } : country_line)) ->
      Hash.add_string hash country;
      add [ plays; audience; spent ])
    countries;
  List.iter (fun (advertiser, { plays; spent; screens }) -> add [ advertiser; plays; spent; By_id.length screens ]) advertisers;
  List.iter
    (fun { campaign; plays; audience; spent; rejections; _ } ->
      add [ campaign.id; plays; audience; spent ];
      Hash.add_float hash (ratio spent campaign.budget);
      Hash.add_float hash (ratio spent audience);
      Array.iter (Hash.add hash) rejections)
    flights;
  Hash.value hash

let () =
  let sites = Array.map (fun screen -> { screen; hourly = Pool.hourly_impressions screen }) (Pool.make 2_000 5) in
  let campaign_rng = Rng.create 5 in
  let campaigns = List.init 500 (fun n -> draw_campaign campaign_rng (n + 1)) in
  Bench.run (fun i -> hash_report (simulate_day sites campaigns i))
