open Feeds

let start = 1_798_020_000
let snapshot_count = 7
let codes = [| "clear"; "fair"; "partly"; "overcast"; "drizzle"; "showers"; "sleet"; "snow"; "mist"; "haze" |]
let teams = [| "Malmö FF"; "Brighton & Hove"; "Queen's Park"; "Atlético"; "Brøndby"; "Köln"; "Ajax"; "Cork City" |]
let statuses = [| "live"; "live"; "scheduled"; "scheduled"; "scheduled"; "final"; "postponed"; "suspended" |]

let skus =
  [
    "umbrella";
    "lemonade";
    "scarf";
    "flat-white";
    "poncho";
    "sun-cream";
    "gloves";
    "iced-tea";
    "boots";
    "cap";
    "muffin";
    "thermos";
  ]

let taken_at s = start + (s * 10_800)

(* Fields are evaluated in no fixed order, so every draw gets a [let] of its own. *)

let pick rng options = options.(Rng.below rng (Array.length options))

let draw_observation rng now city : raw_observation =
  let at = now - Rng.below rng 3600 in
  let code = pick rng codes in
  let temp_deci = match Rng.below rng 20 with 0 -> None | 1 -> Some 9999 | _ -> Some (Rng.below rng 480 - 120) in
  { city; at; code; temp_deci }

let draw_score rng =
  let home_goals = Rng.below rng 5 in
  { home_goals; away_goals = Rng.below rng 5 }

let draw_match rng now id : raw_match =
  let country = pick rng Pool.countries in
  let home = pick rng teams in
  let away = pick rng teams in
  let kickoff = now - 7200 + Rng.below rng 43_200 in
  let status = pick rng statuses in
  let score = if Rng.below rng 4 <> 0 then Some (draw_score rng) else None in
  let updated_at = now - Rng.below rng 900 in
  { id; country; home; away; kickoff; status; score; updated_at }

let draw_level rng sku =
  let qty = Rng.below rng 40 - 2 in
  { sku; qty; reserved = (if Rng.below rng 3 = 0 then Some (Rng.below rng 8) else None) }

let draw_store rng now city =
  let updated_at = now - Rng.below rng 4500 in
  { city; updated_at; levels = List.map (draw_level rng) skus }

let draw_price rng now country sku : raw_price =
  let cents = Rng.below rng 3000 - 50 in
  let list_cents = if Rng.below rng 2 = 0 then Some (1500 + Rng.below rng 2500) else None in
  { country; sku; cents; list_cents; valid_until = now - 600 + Rng.below rng 20_000 }

let draw_snapshot cities s =
  let rng = Rng.create (100 + s) in
  let now = taken_at s in
  let observations = List.map (draw_observation rng now) (cities @ cities) in
  let matches = List.init 200 (draw_match rng now) in
  let stores = List.map (draw_store rng now) (cities @ List.filteri (fun k _ -> k mod 10 = 0) cities) in
  let prices =
    List.concat_map (fun country -> List.map (draw_price rng now country) skus) (Array.to_list Pool.countries)
  in
  (* The feed with the number of the snapshot lost its last two characters. *)
  let write feed name records =
    let text = Yojson.Basic.to_string (`Assoc [ (name, `List records) ]) in
    if feed = s then String.drop_last 2 text else text
  in
  {
    weather_text = write 0 "observations" (List.map json_of_observation observations);
    fixtures_text = write 1 "matches" (List.map json_of_match matches);
    stock_text = write 2 "stores" (List.map json_of_store stores);
    prices_text = write 3 "prices" (List.map json_of_price prices);
  }

(** In order of appearance. *)
let cities_of pool =
  let seen = By_name.create 128 in
  let is_new city =
    let is_new = not (By_name.mem seen city) in
    if is_new then By_name.add seen city ();
    is_new
  in
  List.filter is_new (List.map (fun (screen : Pool.screen) -> screen.city) pool)

let json_of_state name { status; kept; rejected; _ } =
  let status = match status with Available -> "ok" | Unavailable -> "unavailable" in
  `Assoc [ ("name", `String name); ("status", `String status); ("kept", `Int kept); ("rejected", `Int rejected) ]

let () =
  let pool = Array.to_list (Pool.make 25_000 1) in
  let snapshots = Array.init snapshot_count (draw_snapshot (cities_of pool)) in
  Bench.run (fun i ->
      let s = i mod snapshot_count in
      let now = taken_at s + Rng.below (Rng.create i) 1800 in
      let feeds = load_all snapshots.(s) in
      let decide (screen : Pool.screen) = Rules.decide feeds now screen Rules.campaigns.((screen.id + i) mod 4) in
      let states =
        [
          json_of_state "weather" feeds.weather;
          json_of_state "fixtures" feeds.fixtures;
          json_of_state "stock" feeds.stock;
          json_of_state "prices" feeds.prices;
        ]
      in
      let decisions = Json.of_list Rules.json_of_decision (List.map decide pool) in
      let text =
        Yojson.Basic.to_string (`Assoc [ ("now", `Int now); ("feeds", `List states); ("decisions", decisions) ])
      in
      let hash = Hash.create () in
      if i mod 8 = 7 then Hash.add_bytes hash (String.to_bytes text) else Hash.add hash (String.length text);
      Hash.value hash)
