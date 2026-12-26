let min_timeout_ms = 80
let network_margin_ms = 20
let default_floor_micros = 500_000

let auction_of : int -> Partner.auction option = function
  | 1 -> Some First_price
  | 2 -> Some Second_price
  | 3 -> Some Fixed
  | _ -> None

let eur_rate = function
  | "EUR" -> Some 1_000_000
  | "GBP" -> Some 1_172_000
  | "DKK" -> Some 134_000
  | "NOK" -> Some 85_300
  | "SEK" -> Some 88_100
  | _ -> None

let venue_of = function
  | "transit.airports" -> Some "airport"
  | "transit.buses.shelter" -> Some "bus_shelter"
  | "transit.subway" -> Some "metro"
  | "transit.train_stations" -> Some "rail"
  | "retail.gas_stations" -> Some "petrol"
  | "retail.grocery" -> Some "supermarket"
  | "retail.malls" -> Some "mall"
  | "retail.convenience" -> Some "retail"
  | "outdoor.urban_panels" -> Some "street"
  | "health.gyms" -> Some "gym"
  | "education.colleges" -> Some "university"
  | "office.lobbies" -> Some "office"
  | "leisure.bars" -> Some "pub"
  | "leisure.cafes" -> Some "cafe"
  | "leisure.cinemas" -> Some "cinema"
  | "leisure.stadiums" -> Some "stadium"
  | _ -> None

let country_of = function
  | "AUT" -> Some "AT"
  | "BEL" -> Some "BE"
  | "DNK" -> Some "DK"
  | "EST" -> Some "EE"
  | "ESP" -> Some "ES"
  | "FIN" -> Some "FI"
  | "FRA" -> Some "FR"
  | "GBR" -> Some "GB"
  | "IRL" -> Some "IE"
  | "NLD" -> Some "NL"
  | "NOR" -> Some "NO"
  | "SWE" -> Some "SE"
  | _ -> None

let category_of = function
  | "IAB7" -> Some "health"
  | "IAB8" -> Some "alcohol"
  | "IAB9" -> Some "gambling"
  | "IAB11" -> Some "politics"
  | "IAB14" -> Some "dating"
  | "IAB23" -> Some "religion"
  | "IAB25" -> Some "adult"
  | _ -> None

(** [a * b / 1_000_000], rounded down for positive numbers. *)
let scale a b = a * b / 1_000_000

let or_empty = Option.value ~default:[]

(** Each category once, in the order of the first code that means it. *)
let blocked_categories codes =
  let add categories code =
    match category_of (List.hd (String.split_on_char '-' code)) with
    | Some category when not (List.exists (String.equal category) categories) -> category :: categories
    | _ -> categories
  in
  List.rev (List.fold_left add [] codes)

let size_of width height : Partner.size option =
  match (width, height) with
  | Some width, Some height ->
      Some { resolution = Printf.sprintf "%dx%d" width height; orientation = (if height > width then Portrait else Landscape) }
  | _ -> None

let size_of_imp : Request.imp -> Partner.size option = function
  | { video = Some { w; h; _ }; _ } | { video = None; banner = Some { w; h; _ }; _ } -> size_of w h
  | { video = None; banner = None; _ } -> None

let deal_of auction rate spot_floor (deal : Request.deal) : Partner.deal =
  {
    deal = deal.id;
    floor_micros = Option.fold deal.bidfloor ~none:spot_floor ~some:(fun floor -> scale floor rate);
    pricing = Option.value (Option.bind deal.at auction_of) ~default:auction;
    seats = or_empty deal.wseat;
  }

(** [None] if the spot is not usable. *)
let spot_of auction currency received_at (imp : Request.imp) : Partner.spot option =
  let media : (Partner.media * string list * (int * int)) option =
    match (imp.video, imp.banner) with
    | Some { mimes; minduration; maxduration; _ }, _ ->
        Some (Video, mimes, (Option.value minduration ~default:5, Option.value maxduration ~default:15))
    | None, Some { mimes; _ } -> Some (Image, mimes, (5, 15))
    | None, None -> None
  in
  match (media, eur_rate (Option.value imp.bidfloorcur ~default:currency)) with
  | Some (media, mimes, ((shortest, longest) as seconds)), Some rate
    when shortest <= longest && Option.value imp.bidfloor ~default:0 >= 0 ->
      let floor_micros = Option.fold imp.bidfloor ~none:default_floor_micros ~some:(fun floor -> scale floor rate) in
      let private_auction = Option.bind imp.pmp (fun pmp -> pmp.private_auction) in
      let deals = or_empty (Option.bind imp.pmp (fun pmp -> pmp.deals)) in
      Some
        {
          spot = imp.id;
          media;
          mimes;
          seconds;
          floor_micros;
          impressions_milli = Option.fold imp.qty ~none:1000 ~some:(fun (qty : Request.quantity) -> qty.multiplier);
          play_at = Option.fold imp.dt ~none:(received_at + 60_000) ~some:(fun seconds -> seconds * 1000);
          is_open = (match private_auction with Some 1 -> false | _ -> true);
          deals = List.map (deal_of auction rate floor_micros) deals;
        }
  | _ -> None

let totals_of (spots : Partner.spot list) : Partner.totals =
  let sum value = List.fold_left (fun sum spot -> sum + value spot) 0 spots in
  {
    spots = List.length spots;
    impressions_milli = sum (fun spot -> spot.impressions_milli);
    min_spend_micros = sum (fun spot -> scale spot.floor_micros spot.impressions_milli);
  }

let ( let* ) = Result.bind
let require reason = Option.to_result ~none:reason
let ensure reason condition = if condition then Ok () else Error reason

let accept (request : Request.t) request_id received_at : (Partner.request, Partner.reason) result =
  let* dooh = require Partner.Missing_screen request.dooh in
  let* code = require Partner.Missing_screen dooh.id in
  let timeout = Option.value request.tmax ~default:300 in
  let* () = ensure Partner.Timeout_too_short (timeout >= min_timeout_ms) in
  let* auction = require Partner.Unsupported_auction (auction_of (Option.value request.at ~default:2)) in
  let currency = match request.cur with Some (first :: _) -> first | _ -> "EUR" in
  let* (_ : int) = require Partner.Unsupported_currency (eur_rate currency) in
  let* venue = require Partner.Unknown_venue (List.find_map venue_of (or_empty dooh.venuetype)) in
  let spot_with_size imp =
    Option.map (fun spot -> (spot, size_of_imp imp)) (spot_of auction currency received_at imp)
  in
  let spots, sizes = List.split (List.filter_map spot_with_size (or_empty request.imp)) in
  let* () = ensure Partner.No_usable_spot (not (List.is_empty spots)) in
  let device_size = Option.bind request.device (fun device -> size_of device.w device.h) in
  let geo = Option.bind request.device (fun device -> device.geo) in
  let schain = Option.bind request.source (fun source -> source.schain) in
  let nodes = Option.fold schain ~none:[] ~some:(fun (chain : Request.supply_chain) -> chain.nodes) in
  Ok
    {
      Partner.request_id;
      received_at;
      respond_by = received_at + timeout - network_margin_ms;
      auction;
      currency = "EUR";
      test = (match request.test with Some 1 -> true | _ -> false);
      screen =
        {
          code;
          name = dooh.name;
          publisher = Option.bind dooh.publisher (fun publisher -> publisher.id);
          venue;
          country = Option.bind (Option.bind geo (fun geo -> geo.country)) country_of;
          city = Option.bind geo (fun geo -> geo.city);
          lat = Option.bind geo (fun geo -> geo.lat);
          lon = Option.bind geo (fun geo -> geo.lon);
          size = List.find_map Fun.id (device_size :: sizes);
        };
      spots;
      blocked_categories = blocked_categories (or_empty request.bcat);
      blocked_advertisers = or_empty request.badv;
      sellers = List.map (fun (node : Request.supply_node) -> node.asi ^ "/" ^ node.sid) nodes;
      totals = totals_of spots;
    }

let translate text received_at : Partner.reply =
  match Request.of_json (Yojson.Basic.from_string text) with
  | exception (Yojson.Json_error _ | Json.Error _) -> Rejected { request_id = None; reason = Malformed }
  | { id = None; _ } -> Rejected { request_id = None; reason = Missing_id }
  | { id = Some id; _ } as request -> (
      match accept request id received_at with
      | Ok request -> Accepted request
      | Error reason -> Rejected { request_id = Some id; reason })
