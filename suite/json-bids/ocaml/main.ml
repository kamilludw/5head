let now = 1_798_000_000_000
let request_count = 4096
let country_codes = [| "AUT"; "BEL"; "DNK"; "EST"; "ESP"; "FIN"; "FRA"; "GBR"; "IRL"; "NLD"; "NOR"; "SWE" |]

(** In the order of the pool's venues. *)
let venue_types =
  [|
    "transit.airports";
    "transit.buses.shelter";
    "leisure.cafes";
    "leisure.cinemas";
    "health.gyms";
    "retail.malls";
    "transit.subway";
    "office.lobbies";
    "retail.gas_stations";
    "leisure.bars";
    "transit.train_stations";
    "retail.convenience";
    "leisure.stadiums";
    "outdoor.urban_panels";
    "retail.grocery";
    "education.colleges";
  |]

let categories =
  [| "IAB7-39"; "IAB7-42"; "IAB8-5"; "IAB8-18"; "IAB9-7"; "IAB11-4"; "IAB14-1"; "IAB23"; "IAB25-3"; "IAB26"; "IAB24" |]

let currencies = [| "EUR"; "GBP"; "DKK"; "NOK"; "SEK" |]
let publishers = [| "Café Média"; "Nordlicht \"Außen\""; "Señal & Co"; "Big Screen 🎬" |]

let user_agent =
  "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2"

(** The ten ways in which one request in ten is broken. *)
type defect = Cut | Type | Id | Dooh | Tmax | At | Cur | Venue | Imp | Media

let defects = [| Cut; Type; Id; Dooh; Tmax; At; Cur; Venue; Imp; Media |]

(* The members of an object are evaluated in no fixed order, so every draw gets a [let] of its own. *)

let pick rng options = options.(Rng.below rng (Array.length options))
let draw_int rng low range = `Int (low + Rng.below rng range)

(** Null every second time on average. *)
let maybe rng draw = if Rng.below rng 2 = 0 then draw () else `Null

(** [min] to [min + range - 1] items. *)
let draw_list rng min range draw = `List (List.init (min + Rng.below rng range) draw)

let strings texts : Json.t = Json.of_list Json.of_string texts
let draw_id rng = String.concat "-" (List.init 4 (fun _ -> Int.to_string (10_000_000 + Rng.below rng 90_000_000)))
let index_of names name = Option.get (Array.find_index (String.equal name) names)
let in_millionths degrees = Float.to_int (Float.floor (degrees *. 1_000_000.))

let geo_of (s : Pool.screen) =
  `Assoc
    [
      ("city", `String s.city);
      ("country", `String country_codes.(index_of Pool.countries s.country));
      ("lat", `Int (in_millionths s.lat));
      ("lon", `Int (in_millionths s.lon));
      ("type", `Int 1);
    ]

let draw_device rng (s : Pool.screen) =
  let geo = maybe rng (fun () -> geo_of s) in
  let ifa = draw_id rng in
  let ip = List.init 3 (fun _ -> Int.to_string (Rng.below rng 256)) in
  Json.compact
    [
      ("devicetype", `Int 8);
      ("geo", geo);
      ("h", `Int s.height);
      ("ifa", `String ifa);
      ("ip", `String (String.concat "." ("10" :: ip)));
      ("os", `String "Linux");
      ("ua", `String user_agent);
      ("w", `Int s.width);
    ]

let draw_dooh rng (s : Pool.screen) ~venue_types =
  let publisher = Printf.sprintf "pub-%d" (Rng.below rng 200) in
  let publisher_name = pick rng publishers in
  `Assoc
    [
      ("domain", `String "screens.example.com");
      ("id", `String s.code);
      ("name", `String s.name);
      ("publisher", `Assoc [ ("id", `String publisher); ("name", `String publisher_name) ]);
      ("venuetype", strings venue_types);
      ("venuetypetax", `Int 1);
    ]

let draw_source rng =
  let draw_node n =
    let sid = Int.to_string (Rng.below rng 100_000) in
    `Assoc [ ("asi", `String (Printf.sprintf "ssp%d.example" n)); ("hp", `Int 1); ("sid", `String sid) ]
  in
  let nodes = draw_list rng 1 3 draw_node in
  let tid = draw_id rng in
  let schain = `Assoc [ ("complete", `Int 1); ("nodes", nodes); ("ver", `String "1.0") ] in
  `Assoc [ ("fd", `Int 1); ("schain", schain); ("tid", `String tid) ]

let draw_deal rng =
  let at = maybe rng (fun () -> draw_int rng 1 3) in
  let bidfloor = maybe rng (fun () -> draw_int rng 0 20_000_000) in
  let id = Printf.sprintf "deal-%d" (Rng.below rng 5000) in
  let draw_seat _ = `String (Printf.sprintf "seat-%d" (Rng.below rng 90)) in
  let wseat = maybe rng (fun () -> draw_list rng 1 3 draw_seat) in
  Json.compact [ ("at", at); ("bidfloor", bidfloor); ("id", `String id); ("wseat", wseat) ]

let draw_pmp rng =
  let deals = draw_list rng 1 3 (fun _ -> draw_deal rng) in
  let private_auction = draw_int rng 0 2 in
  `Assoc [ ("deals", deals); ("private_auction", private_auction) ]

let draw_video rng (s : Pool.screen) =
  let maxduration = maybe rng (fun () -> draw_int rng 10 20) in
  let minduration = maybe rng (fun () -> draw_int rng 3 9) in
  Json.compact
    [
      ("h", `Int s.height);
      ("maxduration", maxduration);
      ("mimes", strings [ "video/mp4"; "video/webm" ]);
      ("minduration", minduration);
      ("protocols", `List [ `Int 2; `Int 3; `Int 5; `Int 6 ]);
      ("w", `Int s.width);
    ]

let banner_of (s : Pool.screen) =
  `Assoc [ ("h", `Int s.height); ("mimes", strings [ "image/jpeg"; "image/png" ]); ("w", `Int s.width) ]

let draw_imp rng s ~has_media number =
  let is_banner = has_media && Rng.below rng 3 = 0 in
  let bidfloor = maybe rng (fun () -> draw_int rng (-500_000) 20_000_000) in
  let bidfloorcur = maybe rng (fun () -> `String (pick rng currencies)) in
  let dt = maybe rng (fun () -> draw_int rng (now / 1000) 600) in
  let pmp = maybe rng (fun () -> draw_pmp rng) in
  let draw_quantity () =
    let multiplier = draw_int rng 100 20_000 in
    `Assoc [ ("multiplier", multiplier); ("sourcetype", `Int 1) ]
  in
  let qty = maybe rng draw_quantity in
  let video = if has_media && not is_banner then draw_video rng s else `Null in
  Json.compact
    [
      ("banner", if is_banner then banner_of s else `Null);
      ("bidfloor", bidfloor);
      ("bidfloorcur", bidfloorcur);
      ("dt", dt);
      ("id", `String (Int.to_string number));
      ("instl", `Int 1);
      ("pmp", pmp);
      ("qty", qty);
      ("secure", `Int 1);
      ("video", video);
    ]

let draw_request rng (s : Pool.screen) =
  let defect = if Rng.below rng 10 = 0 then Some (pick rng defects) else None in
  let at = match defect with Some At -> `Int 7 | _ -> maybe rng (fun () -> draw_int rng 1 3) in
  let draw_brand _ = `String (Printf.sprintf "brand%d.example" (Rng.below rng 500)) in
  let badv = maybe rng (fun () -> draw_list rng 0 6 draw_brand) in
  let bcat = maybe rng (fun () -> draw_list rng 0 8 (fun _ -> `String (pick rng categories))) in
  let cur =
    match defect with Some Cur -> strings [ "XBT" ] | _ -> maybe rng (fun () -> strings [ pick rng currencies; "USD" ])
  in
  let device = if Rng.below rng 8 <> 0 then draw_device rng s else `Null in
  let dooh =
    match defect with
    | Some Dooh -> `Null
    | Some Venue -> draw_dooh rng s ~venue_types:[ "space.station" ]
    | _ -> draw_dooh rng s ~venue_types:[ "partner.custom"; venue_types.(index_of Pool.venues s.venue) ]
  in
  let id = match defect with Some Id -> `Null | _ -> `String (draw_id rng) in
  let has_media = match defect with Some Media -> false | _ -> true in
  let imp =
    match defect with Some Imp -> `List [] | _ -> draw_list rng 1 4 (fun k -> draw_imp rng s ~has_media (k + 1))
  in
  let gdpr = draw_int rng 0 2 in
  let source = maybe rng (fun () -> draw_source rng) in
  let test = maybe rng (fun () -> draw_int rng 0 2) in
  let tmax =
    match defect with
    | Some Tmax -> `Int 40
    | Some Type -> `String "120"
    | _ -> maybe rng (fun () -> draw_int rng 100 400)
  in
  let regs = `Assoc [ ("coppa", `Int 0); ("ext", `Assoc [ ("gdpr", gdpr) ]); ("gpp_sid", `List [ `Int 2; `Int 6 ]) ] in
  let request =
    Json.compact
      [
        ("at", at);
        ("badv", badv);
        ("bcat", bcat);
        ("cur", cur);
        ("device", device);
        ("dooh", dooh);
        ("id", id);
        ("imp", imp);
        ("regs", regs);
        ("source", source);
        ("test", test);
        ("tmax", tmax);
      ]
  in
  let text = Yojson.Basic.to_string request in
  match defect with Some Cut -> String.drop_last 1 text | _ -> text

let () =
  let setup = Rng.create 3 in
  let requests = Array.map (draw_request setup) (Pool.make request_count 1) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let start = Rng.below (Rng.create i) request_count in
      for k = 0 to 2999 do
        let received_at = now + (60_000 * i) + k in
        let reply = Translate.translate requests.((start + k) mod request_count) received_at in
        let text = Yojson.Basic.to_string (Partner.json_of_reply reply) in
        if i mod 8 = 7 then Hash.add_bytes hash (String.to_bytes text) else Hash.add hash (String.length text)
      done;
      Hash.value hash)
