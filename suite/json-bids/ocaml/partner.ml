(* The outgoing dialect. *)

type auction = First_price | Second_price | Fixed
type orientation = Portrait | Landscape
type size = { resolution : string; orientation : orientation }

type screen = {
  code : string;
  name : string option;
  publisher : string option;
  venue : string;
  country : string option;
  city : string option;
  lat : int option;
  lon : int option;
  size : size option;
}

type deal = { deal : string; floor_micros : int; pricing : auction; seats : string list }
type media = Video | Image

type spot = {
  spot : string;
  media : media;
  mimes : string list;
  seconds : int * int;
  floor_micros : int;
  impressions_milli : int;
  play_at : int;
  is_open : bool;
  deals : deal list;
}

type totals = { spots : int; impressions_milli : int; min_spend_micros : int }

type request = {
  request_id : string;
  received_at : int;
  respond_by : int;
  auction : auction;
  currency : string;
  test : bool;
  screen : screen;
  spots : spot list;
  blocked_categories : string list;
  blocked_advertisers : string list;
  sellers : string list;
  totals : totals;
}

type reason =
  | Malformed
  | Missing_id
  | Missing_screen
  | Timeout_too_short
  | Unsupported_auction
  | Unsupported_currency
  | Unknown_venue
  | No_usable_spot

type reply = Accepted of request | Rejected of { request_id : string option; reason : reason }

let of_auction auction =
  Json.of_string (match auction with First_price -> "first_price" | Second_price -> "second_price" | Fixed -> "fixed")

let of_orientation orientation = Json.of_string (match orientation with Portrait -> "portrait" | Landscape -> "landscape")
let of_strings = Json.of_list Json.of_string

let of_screen { code; name; publisher; venue; country; city; lat; lon; size } =
  Json.compact
    [
      ("code", `String code);
      ("name", Json.of_option Json.of_string name);
      ("publisher", Json.of_option Json.of_string publisher);
      ("venue", `String venue);
      ("country", Json.of_option Json.of_string country);
      ("city", Json.of_option Json.of_string city);
      ("lat", Json.of_option Json.of_int lat);
      ("lon", Json.of_option Json.of_int lon);
      ("resolution", Json.of_option (fun size -> `String size.resolution) size);
      ("orientation", Json.of_option (fun size -> of_orientation size.orientation) size);
    ]

let of_deal { deal; floor_micros; pricing; seats } =
  `Assoc
    [
      ("deal", `String deal);
      ("floorMicros", `Int floor_micros);
      ("pricing", of_auction pricing);
      ("seats", of_strings seats);
    ]

let of_spot { spot; media; mimes; seconds = shortest, longest; floor_micros; impressions_milli; play_at; is_open; deals } =
  `Assoc
    [
      ("spot", `String spot);
      ("media", `String (match media with Video -> "video" | Image -> "image"));
      ("mimes", of_strings mimes);
      ("seconds", `List [ `Int shortest; `Int longest ]);
      ("floorMicros", `Int floor_micros);
      ("impressionsMilli", `Int impressions_milli);
      ("playAt", `Int play_at);
      ("open", `Bool is_open);
      ("deals", Json.of_list of_deal deals);
    ]

let of_totals { spots; impressions_milli; min_spend_micros } =
  `Assoc
    [ ("spots", `Int spots); ("impressionsMilli", `Int impressions_milli); ("minSpendMicros", `Int min_spend_micros) ]

let of_request request =
  `Assoc
    [
      ("requestId", `String request.request_id);
      ("receivedAt", `Int request.received_at);
      ("respondBy", `Int request.respond_by);
      ("auction", of_auction request.auction);
      ("currency", `String request.currency);
      ("test", `Bool request.test);
      ("screen", of_screen request.screen);
      ("spots", Json.of_list of_spot request.spots);
      ( "blocked",
        `Assoc
          [
            ("categories", of_strings request.blocked_categories); ("advertisers", of_strings request.blocked_advertisers);
          ] );
      ("sellers", of_strings request.sellers);
      ("totals", of_totals request.totals);
    ]

let name_of_reason = function
  | Malformed -> "malformed"
  | Missing_id -> "missing_id"
  | Missing_screen -> "missing_screen"
  | Timeout_too_short -> "timeout_too_short"
  | Unsupported_auction -> "unsupported_auction"
  | Unsupported_currency -> "unsupported_currency"
  | Unknown_venue -> "unknown_venue"
  | No_usable_spot -> "no_usable_spot"

let json_of_reply = function
  | Accepted request -> of_request request
  | Rejected { request_id; reason } ->
      Json.compact
        [ ("requestId", Json.of_option Json.of_string request_id); ("rejected", `String (name_of_reason reason)) ]
