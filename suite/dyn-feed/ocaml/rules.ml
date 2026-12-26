open Feeds

(** [until] and [below] are exclusive. *)
type condition =
  | Sky of sky list
  | Temperature of { from : int; below : int }
  | Match_live
  | Match_soon
  | Stock of { at_least : int }
  | Discount of { at_least_pct : int }
  | Hours of { from : int; until : int }
  | Venue of string list

type variant = { name : string; conditions : condition list }

(** Seconds. *)
type max_age = { weather : int; fixtures : int; stock : int }

type campaign = {
  id : string;
  sku : string;
  max_age : max_age;
  variants : variant list;  (** in order of preference; the last one has no conditions *)
}

let campaigns =
  [|
    {
      id = "rainwear";
      sku = "umbrella";
      max_age = { weather = 3600; fixtures = 900; stock = 7200 };
      variants =
        [
          { name = "rain-deal"; conditions = [ Sky [ Rain; Snow ]; Stock { at_least = 5 }; Discount { at_least_pct = 20 } ] };
          { name = "rain-nearby"; conditions = [ Sky [ Rain; Snow ]; Stock { at_least = 1 } ] };
          { name = "grey-commute"; conditions = [ Sky [ Cloud; Fog ]; Venue [ "bus_shelter"; "metro"; "rail"; "street" ] ] };
          { name = "dry-deal"; conditions = [ Discount { at_least_pct = 30 } ] };
          { name = "cold-snap"; conditions = [ Temperature { from = -600; below = 50 } ] };
          { name = "brand"; conditions = [] };
        ];
    };
    {
      id = "cold-drinks";
      sku = "lemonade";
      max_age = { weather = 5400; fixtures = 600; stock = 3600 };
      variants =
        [
          { name = "heatwave"; conditions = [ Temperature { from = 280; below = 600 }; Stock { at_least = 10 } ] };
          { name = "sunny-match"; conditions = [ Sky [ Sun ]; Match_live ] };
          { name = "warm-deal"; conditions = [ Temperature { from = 200; below = 600 }; Discount { at_least_pct = 15 } ] };
          { name = "evening"; conditions = [ Hours { from = 17; until = 23 }; Venue [ "cinema"; "mall"; "pub"; "stadium" ] ] };
          { name = "in-stock"; conditions = [ Stock { at_least = 20 } ] };
          { name = "brand"; conditions = [] };
        ];
    };
    {
      id = "match-day";
      sku = "scarf";
      max_age = { weather = 7200; fixtures = 1800; stock = 7200 };
      variants =
        [
          { name = "live-score"; conditions = [ Match_live; Venue [ "gym"; "metro"; "pub"; "stadium"; "street" ] ] };
          { name = "kick-off-soon"; conditions = [ Match_soon; Stock { at_least = 1 } ] };
          { name = "cold-stand"; conditions = [ Temperature { from = -600; below = 80 }; Stock { at_least = 1 } ] };
          { name = "after-work"; conditions = [ Hours { from = 16; until = 20 }; Discount { at_least_pct = 10 } ] };
          { name = "brand"; conditions = [] };
        ];
    };
    {
      id = "coffee";
      sku = "flat-white";
      max_age = { weather = 1800; fixtures = 1200; stock = 5400 };
      variants =
        [
          { name = "frosty"; conditions = [ Temperature { from = -600; below = 30 }; Hours { from = 5; until = 20 } ] };
          { name = "rainy-break"; conditions = [ Sky [ Rain; Fog ]; Venue [ "office"; "retail"; "university" ] ] };
          { name = "half-time"; conditions = [ Match_live; Venue [ "pub"; "stadium" ] ] };
          { name = "offer"; conditions = [ Discount { at_least_pct = 25 }; Stock { at_least = 1 } ] };
          { name = "morning"; conditions = [ Hours { from = 5; until = 11 } ] };
          { name = "brand"; conditions = [] };
        ];
    };
  |]

let hour = 3600
let soon = 4 * hour
let utc_offset = function "GB" | "IE" -> 0 | "EE" | "FI" -> 2 | _ -> 1

(** What a rule may look at, with stale data already gone. *)
type live = {
  now : int;
  local_hour : int;
  venue : string;
  weather : weather option;
  fixture : fixture option;
  available : int option;
  price : price option;
}

type decision = {
  screen : Pool.screen;
  campaign : campaign;
  variant : variant;
  rank : int;
  live : live;
  stale : string list;
  until : int;  (** the next full hour or the first expiry of the data used *)
}

(** The first live match, or else the next one to kick off. *)
let current_fixture now matches =
  match List.find_opt (fun { score; _ } -> Option.is_some score) matches with
  | Some _ as live -> live
  | None -> List.find_opt (fun { kickoff; _ } -> kickoff > now) matches

let holds live = function
  | Sky any ->
      let is_sky (wanted : sky) (sky : sky) = wanted = sky in
      Option.fold live.weather ~none:false ~some:(fun ({ sky; _ } : weather) -> List.exists (is_sky sky) any)
  | Temperature { from; below } ->
      let is_within ({ temp_deci; _ } : weather) = from <= temp_deci && temp_deci < below in
      Option.fold live.weather ~none:false ~some:is_within
  | Match_live -> ( match live.fixture with Some { score = Some _; _ } -> true | _ -> false)
  | Match_soon -> ( match live.fixture with Some { score = None; kickoff; _ } -> kickoff - live.now <= soon | _ -> false)
  | Stock { at_least } -> Option.fold live.available ~none:false ~some:(fun available -> available >= at_least)
  | Discount { at_least_pct } -> Option.fold live.price ~none:false ~some:(fun price -> price.discount_pct >= at_least_pct)
  | Hours { from; until } -> from <= live.local_hour && live.local_hour < until
  | Venue any -> List.exists (String.equal live.venue) any

let decide (feeds : Feeds.t) now (screen : Pool.screen) campaign =
  let until = ref (((now / hour) + 1) * hour) in
  let stale = ref [] in
  (* Drops expired data, and keeps what expired and when the rest will. *)
  let fresh feed expiry found =
    match Option.map expiry found with
    | Some expires when expires <= now ->
        stale := feed :: !stale;
        None
    | Some expires ->
        until := Int.min !until expires;
        found
    | None -> None
  in
  let { weather; fixtures; stock } : max_age = campaign.max_age in
  let weather =
    By_name.find_opt feeds.weather.by_key screen.city |> fresh "weather" (fun (found : weather) -> found.at + weather)
  in
  let fixture =
    Option.bind (By_name.find_opt feeds.fixtures.by_key screen.country) (current_fixture now)
    |> fresh "fixtures" (fun (found : fixture) -> found.at + fixtures)
  in
  let stock = By_name.find_opt feeds.stock.by_key screen.city |> fresh "stock" (fun (found : stock) -> found.at + stock) in
  let price =
    Option.bind (By_name.find_opt feeds.prices.by_key screen.country) (fun by_sku -> By_name.find_opt by_sku campaign.sku)
    |> fresh "prices" (fun found -> found.valid_until)
  in
  let live =
    {
      now;
      local_hour = ((now / hour) + utc_offset screen.country) mod 24;
      venue = screen.venue;
      weather;
      fixture;
      available = Option.bind stock (fun { available; _ } -> By_name.find_opt available campaign.sku);
      price;
    }
  in
  let rec choose rank = function
    | [] -> invalid_arg "the last variant has conditions"
    | variant :: others -> if List.for_all (holds live) variant.conditions then (rank, variant) else choose (rank + 1) others
  in
  let rank, variant = choose 0 campaign.variants in
  { screen; campaign; variant; rank; live; stale = List.rev !stale; until = !until }

let name_of_sky = function Sun -> "sun" | Cloud -> "cloud" | Rain -> "rain" | Snow -> "snow" | Fog -> "fog"

let describe { home; away; score; _ } =
  match score with
  | Some { home_goals; away_goals } -> Printf.sprintf "%s %d–%d %s" home home_goals away_goals away
  | None -> Printf.sprintf "%s v %s" home away

let json_of_live city { weather; fixture; available; price; _ } =
  Json.compact
    [
      ("city", `String city);
      ("sky", Json.of_option (fun (weather : weather) -> `String (name_of_sky weather.sky)) weather);
      ("tempDeci", Json.of_option (fun (weather : weather) -> `Int weather.temp_deci) weather);
      ("match", Json.of_option (fun fixture -> `String (describe fixture)) fixture);
      ("available", Json.of_option Json.of_int available);
      ("cents", Json.of_option (fun price -> `Int price.cents) price);
      ("wasCents", Json.of_option Json.of_int (Option.bind price (fun price -> price.was_cents)));
    ]

let json_of_decision { screen; campaign; variant; rank; live; stale; until } =
  `Assoc
    [
      ("screen", `String screen.code);
      ("campaign", `String campaign.id);
      ("variant", `String variant.name);
      ("rank", `Int rank);
      ("show", json_of_live screen.city live);
      ("stale", Json.of_list Json.of_string stale);
      ("until", `Int until);
    ]
