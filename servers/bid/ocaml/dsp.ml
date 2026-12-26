(* A DSP and the kept-alive connections of one domain to it. *)

open Eio.Std
open Httpun

type t = { index : int; breaker : Breaker.t; host : string; path : string; connections : Client_connection.t Eio.Pool.t }
type bid = { dsp : int; ad_id : string; price_cents : int }
type outcome = Bid of bid | No_bid | Failed

(** Enough never to close a connection only because it is idle. *)
let max_connections = 1000

(** Each connection has a fibre and a switch of its own, which closes the socket as soon as the connection ends. *)
let connect ~sw net host service () =
  let connected, resolver = Promise.create () in
  let abandoned, abandon = Promise.create () in
  let run () =
    Switch.run @@ fun sw ->
    let dial () =
      let address = List.hd (Eio.Net.getaddrinfo_stream ~service net host) in
      Eio.Net.connect ~sw ~options:[ (Eio.Net.Sockopt.TCP_NODELAY, true) ] net address
    in
    match dial () with
    | socket ->
        let connection = Client_connection.create () in
        Promise.resolve_ok resolver connection;
        Connection.run (module Client_connection) connection socket
    | exception (Eio.Io _ as exn) -> Promise.resolve_error resolver exn
  in
  Fiber.fork ~sw (fun () -> Fiber.first run (fun () -> Promise.await abandoned));
  try Promise.await_exn connected
  with Eio.Cancel.Cancelled _ as exn ->
    Promise.resolve abandon ();
    raise exn

let create ~sw net index (url, breaker) =
  let uri = Uri.of_string url in
  let host = Uri.host_with_default uri and port = string_of_int (Option.value (Uri.port uri) ~default:80) in
  let validate connection = not (Client_connection.is_closed connection) in
  let connections = Eio.Pool.create ~validate max_connections (connect ~sw net host port) in
  { index; breaker; host = host ^ ":" ^ port; path = Uri.path_and_query uri; connections }

exception Broken

let post dsp payload connection =
  let answer, resolver = Promise.create () in
  let headers =
    [ ("host", dsp.host); ("content-type", "application/json"); ("content-length", string_of_int (String.length payload)) ]
  in
  let writer =
    Client_connection.request connection
      (Request.create ~headers:(Headers.of_list headers) `POST dsp.path)
      ~error_handler:(fun _ -> ignore (Promise.try_resolve resolver (Error Broken) : bool))
      ~response_handler:(fun { Response.status; _ } body -> Promise.resolve_ok resolver (status, body))
  in
  Body.Writer.write_string writer payload;
  Body.Writer.close writer;
  let status, body = Promise.await_exn answer in
  (status, Web.read_body body)

let bid_of_json dsp = function
  | `Assoc fields -> (
      match (List.assoc_opt "adId" fields, List.assoc_opt "priceCents" fields) with
      | Some (`String ad_id), Some (`Int price_cents) -> Some { dsp = dsp.index; ad_id; price_cents }
      | _ -> None)
  | _ -> None

let judge dsp floor_cents = function
  | `No_content, _ -> No_bid
  | `OK, body -> (
      match Web.parse_json (bid_of_json dsp) body with
      | Some bid when bid.price_cents >= floor_cents -> Bid bid
      | Some _ -> No_bid
      | None -> Failed)
  | _ -> Failed

let ask timeout ~floor_cents payload dsp =
  let send connection =
    try post dsp payload connection
    with exn ->
      Client_connection.shutdown connection;
      raise exn
  in
  let outcome =
    match Eio.Time.Timeout.run_exn timeout (fun () -> Eio.Pool.use dsp.connections send) with
    | answer -> judge dsp floor_cents answer
    | exception (Eio.Time.Timeout | Eio.Io _ | Failure _ | Broken) -> Failed
  in
  Breaker.record dsp.breaker ~succeeded:(match outcome with Bid _ | No_bid -> true | Failed -> false);
  outcome
