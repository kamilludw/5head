module By_name = Hashtbl.Make (String)

type sky = Sun | Cloud | Rain | Snow | Fog
type score = { home_goals : int; away_goals : int }

(* The raw types are what the providers send. *)

type raw_observation = { city : string; at : int; code : string; temp_deci : int option }

type raw_match = {
  id : int;
  country : string;
  home : string;
  away : string;
  kickoff : int;
  status : string;
  score : score option;
  updated_at : int;
}

type raw_level = { sku : string; qty : int; reserved : int option }
type raw_store = { city : string; updated_at : int; levels : raw_level list }
type raw_price = { country : string; sku : string; cents : int; list_cents : int option; valid_until : int }

let observation_of_json json : raw_observation =
  let members = Json.to_members json in
  {
    city = Json.member "city" Json.to_string members;
    at = Json.member "at" Json.to_natural members;
    code = Json.member "code" Json.to_string members;
    temp_deci = Json.member "tempDeci" (Json.to_option Json.to_int) members;
  }

let json_of_observation ({ city; at; code; temp_deci } : raw_observation) =
  `Assoc
    [ ("city", `String city); ("at", `Int at); ("code", `String code); ("tempDeci", Json.of_option Json.of_int temp_deci) ]

let score_of_json json =
  let members = Json.to_members json in
  { home_goals = Json.member "home" Json.to_natural members; away_goals = Json.member "away" Json.to_natural members }

let json_of_score { home_goals; away_goals } = `Assoc [ ("home", `Int home_goals); ("away", `Int away_goals) ]

let match_of_json json : raw_match =
  let members = Json.to_members json in
  {
    id = Json.member "id" Json.to_natural members;
    country = Json.member "country" Json.to_string members;
    home = Json.member "home" Json.to_string members;
    away = Json.member "away" Json.to_string members;
    kickoff = Json.member "kickoff" Json.to_natural members;
    status = Json.member "status" Json.to_string members;
    score = Json.member "score" (Json.to_option score_of_json) members;
    updated_at = Json.member "updatedAt" Json.to_natural members;
  }

let json_of_match { id; country; home; away; kickoff; status; score; updated_at } =
  `Assoc
    [
      ("id", `Int id);
      ("country", `String country);
      ("home", `String home);
      ("away", `String away);
      ("kickoff", `Int kickoff);
      ("status", `String status);
      ("score", Json.of_option json_of_score score);
      ("updatedAt", `Int updated_at);
    ]

let level_of_json json : raw_level =
  let members = Json.to_members json in
  {
    sku = Json.member "sku" Json.to_string members;
    qty = Json.member "qty" Json.to_int members;
    reserved = Json.member "reserved" (Json.to_option Json.to_int) members;
  }

let json_of_level { sku; qty; reserved } =
  `Assoc [ ("sku", `String sku); ("qty", `Int qty); ("reserved", Json.of_option Json.of_int reserved) ]

let store_of_json json : raw_store =
  let members = Json.to_members json in
  {
    city = Json.member "city" Json.to_string members;
    updated_at = Json.member "updatedAt" Json.to_natural members;
    levels = Json.member "levels" (Json.to_list level_of_json) members;
  }

let json_of_store { city; updated_at; levels } =
  `Assoc [ ("city", `String city); ("updatedAt", `Int updated_at); ("levels", Json.of_list json_of_level levels) ]

let price_of_json json : raw_price =
  let members = Json.to_members json in
  {
    country = Json.member "country" Json.to_string members;
    sku = Json.member "sku" Json.to_string members;
    cents = Json.member "cents" Json.to_int members;
    list_cents = Json.member "listCents" (Json.to_option Json.to_int) members;
    valid_until = Json.member "validUntil" Json.to_natural members;
  }

let json_of_price { country; sku; cents; list_cents; valid_until } =
  `Assoc
    [
      ("country", `String country);
      ("sku", `String sku);
      ("cents", `Int cents);
      ("listCents", Json.of_option Json.of_int list_cents);
      ("validUntil", `Int valid_until);
    ]

(* What the rules look at. *)

type weather = { at : int; sky : sky; temp_deci : int }

(** Live if it has a score. *)
type fixture = { id : int; at : int; home : string; away : string; kickoff : int; score : score option }

type stock = { at : int; available : int By_name.t }
type price = { cents : int; was_cents : int option; discount_pct : int; valid_until : int }
type status = Available | Unavailable
type 'a feed = { status : status; mutable kept : int; mutable rejected : int; by_key : 'a By_name.t }

type t = {
  weather : weather feed;
  fixtures : fixture list feed;
  stock : stock feed;
  prices : price By_name.t feed;
}

let empty_feed status = { status; kept = 0; rejected = 0; by_key = By_name.create 128 }
let keep feed = feed.kept <- feed.kept + 1
let reject feed = feed.rejected <- feed.rejected + 1

let sky_of = function
  | "clear" | "fair" -> Some Sun
  | "partly" | "overcast" -> Some Cloud
  | "drizzle" | "showers" -> Some Rain
  | "sleet" | "snow" -> Some Snow
  | "mist" -> Some Fog
  | _ -> None

let add_observation feed ({ city; at; code; temp_deci } : raw_observation) =
  match (sky_of code, temp_deci) with
  | Some sky, Some temp_deci when temp_deci >= -600 && temp_deci <= 600 -> (
      keep feed;
      match By_name.find_opt feed.by_key city with
      | Some (known : weather) when known.at >= at -> ()
      | _ -> By_name.replace feed.by_key city { at; sky; temp_deci })
  | _ -> reject feed

let add_match feed ({ id; country; home; away; kickoff; status; score; updated_at } : raw_match) =
  let add score =
    keep feed;
    let others = Option.value (By_name.find_opt feed.by_key country) ~default:[] in
    By_name.replace feed.by_key country ({ id; at = updated_at; home; away; kickoff; score } :: others)
  in
  match (status, score) with
  | ("final" | "postponed"), _ -> ()
  | "live", Some _ -> add score
  | "scheduled", _ -> add None
  | _ -> reject feed

let earliest_first (a : fixture) (b : fixture) =
  match Int.compare a.kickoff b.kickoff with 0 -> Int.compare a.id b.id | order -> order

let add_store feed { city; updated_at; levels } =
  let available = By_name.create 16 in
  List.iter
    (fun { sku; qty; reserved } ->
      if qty < 0 then reject feed
      else begin
        keep feed;
        By_name.replace available sku (Int.max 0 (qty - Option.value reserved ~default:0))
      end)
    levels;
  match By_name.find_opt feed.by_key city with
  | Some (known : stock) when known.at >= updated_at -> ()
  | _ -> By_name.replace feed.by_key city { at = updated_at; available }

let add_price feed ({ country; sku; cents; list_cents; valid_until } : raw_price) =
  if cents <= 0 then reject feed
  else begin
    keep feed;
    let was_cents = match list_cents with Some list when list > cents -> list_cents | _ -> None in
    let discount_pct = Option.fold was_cents ~none:0 ~some:(fun was -> (was - cents) * 100 / was) in
    let by_sku =
      match By_name.find_opt feed.by_key country with
      | Some by_sku -> by_sku
      | None ->
          let by_sku = By_name.create 16 in
          By_name.add feed.by_key country by_sku;
          by_sku
    in
    By_name.replace by_sku sku { cents; was_cents; discount_pct; valid_until }
  end

(** Reads the records in the member with that name. If anything is wrong with the text, the whole feed is unavailable. *)
let load text name of_json add =
  match Json.member name (Json.to_list of_json) (Json.to_members (Yojson.Basic.from_string text)) with
  | exception (Yojson.Json_error _ | Json.Error _) -> empty_feed Unavailable
  | records ->
      let feed = empty_feed Available in
      List.iter (add feed) records;
      feed

type snapshot = { weather_text : string; fixtures_text : string; stock_text : string; prices_text : string }

let load_all { weather_text; fixtures_text; stock_text; prices_text } =
  let fixtures = load fixtures_text "matches" match_of_json add_match in
  By_name.filter_map_inplace (fun _ matches -> Some (List.sort earliest_first matches)) fixtures.by_key;
  {
    weather = load weather_text "observations" observation_of_json add_observation;
    fixtures;
    stock = load stock_text "stores" store_of_json add_store;
    prices = load prices_text "prices" price_of_json add_price;
  }
