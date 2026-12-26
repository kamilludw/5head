open Engine

let creative_count = 4000
let now = 1_798_000_000
let brands = [| "Café \"Noir\""; "Ben & Søn's"; "Fish <&> Chips"; "Smørrebrød Hús"; "Brød & Co"; "L'Été" |]
let weather = [| "sunny"; "cloudy"; "rain"; "snow"; "fog" |]
let alerts = [| ""; ""; "Wind > 90 km/h"; "Black ice: don't drive"; "Heat & smog" |]
let places = [| "Århus"; "Köln"; "Málaga"; "Bath & Wells"; "King's Lynn"; "Tromsø"; "Oslo S"; "Paris-Est"; "Gent" |]
let dishes = [| "Flat white"; "Mac & cheese"; "Crème brûlée"; "Shepherd's pie"; "Soup \"du jour\""; "Rösti"; "Bao <spicy>" |]
let labels = [| "vegan"; "gluten-free"; "new!"; "< 500 kcal" |]
let products = [| "Umbrella"; "Earbuds \"Pro\""; "Rain coat"; "Men's boots"; "Sun cream 50+"; "Thermos & cup" |]
let teams = [| "Malmö FF"; "Brighton & Hove"; "Queen's Park"; "Atlético"; "Brøndby"; "Köln"; "Ajax"; "Cork City" |]
let trains = [| "IC"; "RE"; "S" |]
let courses = [| "Déjeuner"; "Drinks"; "Sweet & small" |]

(* The members of a list are evaluated in no fixed order, so every draw gets a [let] of its own. *)

let pick rng options = Text options.(Rng.below rng (Array.length options))
let draw_int rng low range = Int (low + Rng.below rng range)
let draw_later rng range = draw_int rng now range
let make_object members = Object (Names.of_seq (List.to_seq members))

(** [min] to [min + extra] items. *)
let draw_list rng min extra draw_item = List (List.init (min + Rng.below rng (extra + 1)) (fun _ -> draw_item rng))

let draw_day rng =
  let at = Int (now + (Rng.below rng 10 * 86_400)) in
  let kind = pick rng weather in
  let high = draw_int rng (-5) 35 in
  let low = draw_int rng (-15) 20 in
  let is_wet = Rng.below rng 3 in
  let rain = Int (is_wet * Rng.below rng 20) in
  make_object [ ("at", at); ("kind", kind); ("high", high); ("low", low); ("rain", rain) ]

let draw_weather rng =
  let kind = pick rng weather in
  let high = draw_int rng (-5) 35 in
  let alert = pick rng alerts in
  let days = draw_list rng 5 5 draw_day in
  make_object [ ("kind", kind); ("high", high); ("alert", alert); ("days", days) ]

let draw_departure rng =
  let at = draw_later rng 7200 in
  let train = text_of (pick rng trains) in
  let line = Text (Printf.sprintf "%s %d" train (1 + Rng.below rng 99)) in
  let destination = pick rng places in
  let via = draw_list rng 0 3 (fun rng -> pick rng places) in
  let platform = draw_int rng 1 24 in
  let delay = if Rng.below rng 3 = 0 then draw_int rng 0 40 else Int 0 in
  make_object
    [ ("at", at); ("line", line); ("to", destination); ("via", via); ("platform", platform); ("delay", delay) ]

let draw_dish rng =
  let name = pick rng dishes in
  let price = draw_int rng 250 2500 in
  let hot = Bool (Rng.below rng 4 = 0) in
  let labels = draw_list rng 0 2 (fun rng -> pick rng labels) in
  make_object [ ("name", name); ("price", price); ("hot", hot); ("labels", labels) ]

let draw_course rng =
  let title = pick rng courses in
  let dishes = draw_list rng 4 4 draw_dish in
  make_object [ ("title", title); ("dishes", dishes) ]

let draw_offer rng =
  let sku = draw_int rng 0 1_000_000 in
  let name = pick rng products in
  let price = draw_int rng 99 150_000 in
  let is_reduced = Rng.below rng 2 in
  let was = Int (is_reduced * (150_000 + Rng.below rng 100_000)) in
  let left = if Rng.below rng 3 = 0 then draw_int rng 1 9 else Int 0 in
  let ends = draw_later rng 1_000_000 in
  make_object [ ("sku", sku); ("name", name); ("price", price); ("was", was); ("left", left); ("ends", ends) ]

let draw_fixture rng =
  let home = pick rng teams in
  let away = pick rng teams in
  let at = draw_later rng 86_400 in
  let live = Bool (Rng.below rng 3 = 0) in
  let goals = draw_int rng 0 5 in
  let against = draw_int rng 0 5 in
  let minute = draw_int rng 1 90 in
  let stake = draw_int rng 0 2_000_000 in
  make_object
    [
      ("home", home);
      ("away", away);
      ("at", at);
      ("live", live);
      ("goals", goals);
      ("against", against);
      ("minute", minute);
      ("stake", stake);
    ]

let draw_feed rng =
  let brand = pick rng brands in
  let now = draw_later rng 86_400 in
  let weather = draw_weather rng in
  let departures = draw_list rng 6 6 draw_departure in
  let menu = draw_list rng 2 1 draw_course in
  let offers = draw_list rng 4 5 draw_offer in
  let fixtures = draw_list rng 6 6 draw_fixture in
  make_object
    [
      ("brand", brand);
      ("now", now);
      ("weather", weather);
      ("departures", departures);
      ("menu", menu);
      ("offers", offers);
      ("fixtures", fixtures);
    ]

let screen_scope (s : Pool.screen) =
  let screen =
    make_object
      [
        ("code", Text s.code);
        ("name", Text s.name);
        ("city", Text s.city);
        ("venue", Text s.venue);
        ("width", Int s.width);
        ("height", Int s.height);
        ("portrait", Bool (s.height > s.width));
        ("tags", List (List.map (fun tag -> Text tag) s.tags));
      ]
  in
  make_object [ ("screen", screen) ]

let () =
  let pool = Pool.make 5000 1 in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let templates = Array.map parse Templates.sources in
      let feeds = Names.create 12 in
      Array.iter (fun country -> Names.add feeds country (draw_feed rng)) Pool.countries;
      for n = 0 to creative_count - 1 do
        let screen = pool.(Rng.below rng (Array.length pool)) in
        let scopes = [ screen_scope screen; Names.find feeds screen.country ] in
        let html = render templates.(n mod Array.length templates) scopes in
        if i mod 8 = 7 then Hash.add_bytes hash (String.to_bytes html) else Hash.add hash (String.length html)
      done;
      Hash.value hash)
