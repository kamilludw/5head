let chain_count = 1000
let pool_size = 2000
let max_wrappers = 5
let systems = [| "Ad Relay"; "Bits & Bids"; "Réseau d'écrans"; "Open <Screen> Exchange" |]

let titles =
  [|
    "Summer \"sale\": 20% off";
    "Café & bar";
    "Nybagt brød <hver dag>";
    "L'été arrive";
    "Kaffee für 2 €";
    "Grand opening 🎉 on Friday";
    "Winter tyres";
    "Zażółć gęślą jaźń";
  |]

let advertisers = [| "Bakery"; "Corner Café"; "Møbler & Lys"; "Tyres > Wheels"; "City Zoo"; "Farmer's Market" |]
let events = [ "start"; "firstQuartile"; "midpoint"; "thirdQuartile"; "complete" ]
let lengths = [| 10; 15; 20; 30 |]
let types = [| "video/mp4"; "video/mp4"; "video/webm"; "image/jpeg" |]

let sizes =
  [| (1080, 1920); (1920, 1080); (768, 1366); (1366, 768); (1280, 720); (540, 960); (2160, 3840); (3840, 2160) |]

module Documents = Hashtbl.Make (String)

type request = { screen : Pool.screen; max_bitrate : int; url : string }
type play = { system : string; inline : Ad.inline; linear : Ad.linear; file : Ad.media }

type ending =
  | Played of play
  | Missing
  | Malformed of Xml.fault
  | Empty
  | Refused
  | Too_deep
  | No_media

let number_of_ending = function
  | Played _ -> 0
  | Missing -> 1
  | Malformed _ -> 2
  | Empty -> 3
  | Refused -> 4
  | Too_deep -> 5
  | No_media -> 6

let error_code = function
  | Played _ -> 0
  | Missing -> 301
  | Malformed _ -> 100
  | Empty -> 303
  | Refused | Too_deep -> 302
  | No_media -> 403

let number_of_fault : Xml.fault -> int = function
  | Unterminated -> 0
  | Mismatch -> 1
  | Entity -> 2
  | Syntax -> 3
  | Value -> 4

(** What the documents of a chain add up to. *)
type collected = { documents : int; impressions : string list; trackings : Ad.tracking list; errors : string list }

(* The ad server. Fields are evaluated in no fixed order, so of several draws each gets a [let] of its own. *)

let pick rng options = options.(Rng.below rng (Array.length options))
let draw_track_url rng kind id = Printf.sprintf "https://track.example/%s?ad=%s&r=%x" kind id (Rng.next rng)

let draw_media rng url : Ad.media =
  let kind = pick rng types in
  let streaming = Rng.below rng 5 = 0 in
  let width, height = pick rng sizes in
  let bitrate = 500 + (Rng.below rng 100 * 100) in
  { kind; streaming; width; height; bitrate; source = Printf.sprintf "%s?w=%d&h=%d" url width height }

let draw_inline rng : Ad.inline =
  let title = pick rng titles in
  let advertiser = pick rng advertisers in
  { title; advertiser; price_cents = 50 + Rng.below rng 5000 }

(** [next] is the URL a wrapper points to; an inline ad has none. *)
let draw_ad rng chain hop next : Ad.t =
  let id = Printf.sprintf "%d-%d" chain hop in
  let system = pick rng systems in
  let errors = List.init (Rng.below rng 2) (fun _ -> draw_track_url rng "error" id ^ "&code=[ERRORCODE]") in
  let impressions = List.init (1 + Rng.below rng 3) (fun _ -> draw_track_url rng "impression" id) in
  let trackings = List.map (fun event : Ad.tracking -> { event; url = draw_track_url rng event id }) events in
  match next with
  | Some next ->
      let body = Ad.Wrapper { next; may_follow = Rng.below rng 20 <> 0 } in
      { id; system; errors; impressions; linear = { Ad.empty_linear with trackings }; body }
  | None ->
      let body = Ad.Inline (draw_inline rng) in
      let seconds = pick rng lengths in
      let click_through = draw_track_url rng "click" id in
      let draw_file k = draw_media rng (Printf.sprintf "https://cdn.example/%d/%d" chain k) in
      let media = List.init (6 + Rng.below rng 8) draw_file in
      { id; system; errors; impressions; linear = { seconds; click_through; trackings; media }; body }

let damage xml = function
  | 2 -> String.take_first (Option.get (String.find_last ~sub:"</Creative>" xml)) xml
  | 3 -> String.replace_first ~sub:"</AdSystem>" ~by:"</AdSytem>" xml
  | 4 -> String.replace_first ~sub:"<AdSystem>" ~by:"<AdSystem>&nbsp;" xml
  | 5 -> String.replace_first ~sub:"bitrate=\"" ~by:"bitrate=\"x" xml
  | _ -> xml

(** Puts the documents of one chain on the server. *)
let publish server rng pool round chain =
  let url_of hop = Printf.sprintf "https://ads.example/v?chain=%d&hop=%d&t=%d" chain hop round in
  let screen = pool.(Rng.below rng pool_size) in
  let max_bitrate = 4000 + Rng.below rng 8000 in
  let few = Rng.below rng 4 in
  let wrappers = if Rng.below rng 50 = 0 then 7 else few in
  let flaw = Rng.below rng 40 in
  for hop = 0 to wrappers do
    let is_last = hop = wrappers in
    let ad = draw_ad rng chain hop (if is_last then None else Some (url_of (hop + 1))) in
    let cdata = Rng.below rng 2 = 0 in
    let references = Rng.below rng 2 = 0 in
    let xml = Ad.write_document (if is_last && flaw = 1 then None else Some ad) { cdata; references } in
    if not is_last then Documents.replace server (url_of hop) xml
    else if flaw <> 0 then Documents.replace server (url_of hop) (damage xml flaw)
  done;
  { screen; max_bitrate; url = url_of 0 }

(* Resolving *)

(** The playable file nearest to the screen in size, then the one with the highest bit rate, then the first. *)
let pick_media media { screen; max_bitrate; _ } =
  let is_playable (file : Ad.media) =
    String.equal file.kind "video/mp4" && (not file.streaming) && file.bitrate <= max_bitrate
    && Bool.equal (file.height > file.width) (screen.height > screen.width)
  in
  let distance (file : Ad.media) = Int.abs (file.width - screen.width) + Int.abs (file.height - screen.height) in
  let better (best : Ad.media) (file : Ad.media) =
    match Int.compare (distance file) (distance best) with
    | 0 -> if file.bitrate > best.bitrate then file else best
    | order -> if order < 0 then file else best
  in
  match List.filter is_playable media with [] -> None | first :: others -> Some (List.fold_left better first others)

let resolve server request =
  let rec follow url may_follow collected =
    if collected.documents > max_wrappers then (Too_deep, collected)
    else
      match Documents.find_opt server url with
      | None -> (Missing, collected)
      | Some xml -> (
          let documents = collected.documents + 1 in
          match Ad.read_document xml with
          | exception Xml.Error { fault; _ } -> (Malformed fault, { collected with documents })
          | None -> (Empty, { collected with documents })
          | Some ad -> (
              let collected =
                {
                  documents;
                  impressions = collected.impressions @ ad.impressions;
                  trackings = collected.trackings @ ad.linear.trackings;
                  errors = collected.errors @ ad.errors;
                }
              in
              match ad.body with
              | Wrapper { next; may_follow = more } ->
                  if may_follow then follow next more collected else (Refused, collected)
              | Inline inline -> (
                  match pick_media ad.linear.media request with
                  | None -> (No_media, collected)
                  | Some file -> (Played { system = ad.system; inline; linear = ad.linear; file }, collected))))
  in
  follow request.url true { documents = 0; impressions = []; trackings = []; errors = [] }

let hash_list hash add items =
  Hash.add hash (List.length items);
  List.iter add items

let hash_resolution hash (ending, { documents; impressions; trackings; errors }) =
  let add_string = Hash.add_string hash in
  Hash.add hash (number_of_ending ending);
  Hash.add hash documents;
  Hash.add hash (match ending with Malformed fault -> number_of_fault fault + 1 | _ -> 0);
  hash_list hash add_string impressions;
  hash_list hash
    (fun ({ event; url } : Ad.tracking) ->
      add_string event;
      add_string url)
    trackings;
  match ending with
  | Played { system; inline; linear; file } ->
      List.iter add_string [ system; inline.title; inline.advertiser ];
      List.iter (Hash.add hash) [ inline.price_cents; linear.seconds ];
      List.iter add_string [ linear.click_through; file.source ];
      Hash.add hash file.bitrate
  | _ ->
      let insert_code = String.replace_first ~sub:"[ERRORCODE]" ~by:(Int.to_string (error_code ending)) in
      hash_list hash (fun url -> add_string (insert_code url)) errors

let () =
  let pool = Pool.make pool_size 5 in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let server = Documents.create 1024 in
      let requests = List.init chain_count (publish server rng pool i) in
      let hash = Hash.create () in
      List.iter (fun request -> hash_resolution hash (resolve server request)) requests;
      Hash.value hash)
