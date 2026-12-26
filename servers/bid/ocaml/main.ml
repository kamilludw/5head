type request = { id : string; screen_id : int; floor_cents : int; category : int }

let request_of_json = function
  | `Assoc fields -> (
      let field name = List.assoc_opt name fields in
      match (field "id", field "screenId", field "floorCents", field "category") with
      | Some (`String id), Some (`Int screen_id), Some (`Int floor_cents), Some (`Int category) ->
          Some { id; screen_id; floor_cents; category }
      | _ -> None)
  | _ -> None

let json_of_request { id; screen_id; floor_cents; category } =
  `Assoc [ ("id", `String id); ("screenId", `Int screen_id); ("floorCents", `Int floor_cents); ("category", `Int category) ]

(** Takes the best bid and the second price so far one bid further. *)
let rank (best, second) (bid : Dsp.bid) =
  match best with
  | Some (best : Dsp.bid) when bid.price_cents <= best.price_cents -> (Some best, Int.max second bid.price_cents)
  | Some best -> (Some bid, best.price_cents)
  | None -> (Some bid, second)

let settle request ~skipped outcomes =
  let bids = List.filter_map (function Dsp.Bid bid -> Some bid | No_bid | Failed -> None) outcomes in
  let no_bids = List.length (List.filter (function Dsp.No_bid -> true | Bid _ | Failed -> false) outcomes) in
  let best, second = List.fold_left rank (None, request.floor_cents) bids in
  let winner =
    match best with
    | Some { dsp; ad_id; _ } -> `Assoc [ ("dsp", `Int dsp); ("adId", `String ad_id); ("priceCents", `Int second) ]
    | None -> `Null
  in
  `Assoc
    [
      ("id", `String request.id);
      ("winner", winner);
      ("bids", `Int (List.length bids));
      ("noBids", `Int no_bids);
      ("failures", `Int (List.length outcomes - List.length bids - no_bids));
      ("skipped", `Int skipped);
    ]

let auction timeout dsps request =
  let closed, opened = List.partition (fun (dsp : Dsp.t) -> Breaker.allows dsp.breaker) dsps in
  let payload = Yojson.Safe.to_string (json_of_request request) in
  Eio.Fiber.List.map (Dsp.ask timeout ~floor_cents:request.floor_cents payload) closed
  |> settle request ~skipped:(List.length opened)

let handle timeout dsps (request : Web.request) =
  match (request.meth, request.path) with
  | `POST, [ "bid" ] -> (
      match Web.read_json request request_of_json with
      | Some bid_request -> Web.json request `OK (auction timeout dsps bid_request)
      | None -> Web.bad_request request)
  | _ -> Web.fallback request

let () =
  let deadline_ms = Option.fold ~none:50 ~some:int_of_string (Sys.getenv_opt "DEADLINE_MS") in
  let is_given url = not (String.equal url "") in
  let urls = Option.value (Sys.getenv_opt "DSPS") ~default:"" |> String.split_on_char ',' |> List.filter is_given in
  let targets = List.map (fun url -> (url, Breaker.create ())) urls in
  Web.serve @@ fun ~sw env ->
  let timeout = Eio.Time.Timeout.seconds env#mono_clock (float deadline_ms /. 1000.) in
  handle timeout (List.mapi (Dsp.create ~sw env#net) targets)
