(* The fake inventory pool. *)

type screen = {
  id : int;
  code : string;
  name : string;
  country : string;
  city : string;
  lat : float;
  lon : float;
  venue : string;
  width : int;
  height : int;
  floor_cents : int;
  weekly_impressions : int;
  open_hour : int;
  close_hour : int;  (** exclusive; at most 24 *)
  blocked_categories : int;  (** bit c is set if advertiser category c may not run here *)
  tags : string list;
}

let category_count = 24
let city_count = 120
let countries = [| "AT"; "BE"; "DK"; "EE"; "ES"; "FI"; "FR"; "GB"; "IE"; "NL"; "NO"; "SE" |]

let venues =
  [| "airport"; "bus_shelter"; "cafe"; "cinema"; "gym"; "mall"; "metro"; "office"; "petrol"; "pub"; "rail"; "retail"; "stadium"; "street"; "supermarket"; "university" |]

let tags =
  [| "24h"; "accessible"; "atrium"; "audio"; "bright"; "canopy"; "central"; "corner"; "curved"; "dimmed"; "double"; "eyelevel"; "food"; "footfall"; "heritage"; "highway"; "indoor"; "landmark"; "leisure"; "night"; "outdoor"; "park"; "premium"; "queue"; "riverside"; "roadside"; "school"; "seaside"; "station"; "tourist"; "transit"; "weekend" |]

let sizes = [| (1080, 1920); (1920, 1080); (768, 1366); (1280, 720); (2160, 3840) |]

let syllables =
  [| "bar"; "cor"; "dun"; "el"; "fen"; "gar"; "hol"; "ing"; "jor"; "kir"; "lun"; "mar"; "nor"; "os"; "pel"; "quin"; "ros"; "sund"; "tor"; "ul"; "ver"; "wick"; "yar"; "zel" |]

let streets = [| "Harbour"; "Station"; "Market"; "Church"; "Mill"; "Castle"; "Bridge"; "Garden"; "King"; "Queen"; "North"; "South" |]

type city = { city_name : string; city_country : string; city_lat : float; city_lon : float }

(* Arguments are evaluated in no fixed order, so every draw gets a [let] of its own. *)
let pick rng options = options.(Rng.below rng (Array.length options))

let make_cities () =
  let rng = Rng.create 7 in
  Array.init city_count (fun i ->
      let first = pick rng syllables in
      let second = pick rng syllables in
      let third = pick rng syllables in
      let north = Rng.float rng *. 28. in
      let east = Rng.float rng *. 38. in
      {
        city_name = Printf.sprintf "%s-%d" (String.capitalize_ascii (first ^ second ^ third)) i;
        city_country = countries.(i mod Array.length countries);
        city_lat = 37. +. north;
        city_lon = -9. +. east;
      })

let make_tags rng =
  let start = Rng.below rng 32 in
  let count = Rng.below rng 5 in
  List.init count (fun k -> tags.((start + (k * 7)) mod 32))

let make_screen cities rng id =
  (* Squaring skews screens towards the first cities. *)
  let u = Rng.float rng in
  let city = cities.(Float.to_int (u *. u *. Float.of_int city_count)) in
  let angle = Rng.float rng *. 6.283185307179586 in
  let distance = Rng.float rng *. 0.15 in
  let width, height = pick rng sizes in
  let open_hour = if Rng.below rng 4 = 0 then 0 else 5 + Rng.below rng 4 in
  let street = pick rng streets in
  let house = 1 + Rng.below rng 300 in
  let north = distance *. Maths.sin angle in
  let east = distance *. Maths.cos angle in
  let venue = pick rng venues in
  let floor_cents = 50 + Rng.below rng 1950 in
  let thousands = Rng.below rng 1000 in
  let weekly_impressions = 500 + (thousands * Rng.below rng 400) in
  let close_hour = if open_hour = 0 then 24 else 20 + Rng.below rng 5 in
  let a = Rng.next rng in
  let b = Rng.next rng in
  let c = Rng.next rng in
  {
    id;
    code = Printf.sprintf "SCR-%06d" id;
    name = Printf.sprintf "%s Street %d" street house;
    country = city.city_country;
    city = city.city_name;
    lat = city.city_lat +. north;
    lon = city.city_lon +. east;
    venue;
    width;
    height;
    floor_cents;
    weekly_impressions;
    open_hour;
    close_hour;
    blocked_categories = a land b land c land 0xffffff;
    tags = make_tags rng;
  }

(** The same pool in every language for the same count and seed. *)
let make count seed =
  let cities = make_cities () in
  let rng = Rng.create seed in
  Array.init count (fun i -> make_screen cities rng (i + 1))

(** What to expect in each hour of the week, Monday 00:00 first; 0 while the screen is off. *)
let hourly_impressions screen =
  let rng = Rng.create screen.id in
  Array.init 168 (fun h ->
      let hour = h mod 24 in
      if hour < screen.open_hour || hour >= screen.close_hour then 0
      else
        let commute = if hour = 8 || hour = 17 then 3 else 1 in
        let weekend = if h >= 120 then 2 else 3 in
        screen.weekly_impressions * commute * weekend * (50 + Rng.below rng 100) / 50_000)

let hash_screen hash s =
  Hash.add hash s.id;
  List.iter (Hash.add_string hash) [ s.code; s.name; s.country; s.city; s.venue ];
  List.iter (Hash.add_string hash) s.tags;
  Hash.add_float hash s.lat;
  Hash.add_float hash s.lon;
  List.iter (Hash.add hash) [ s.width; s.height; s.floor_cents; s.weekly_impressions; s.open_hour; s.close_hour; s.blocked_categories ]
