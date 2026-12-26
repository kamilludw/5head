(* The little that the three services share. *)

open Eio.Std
open Httpun

type request = {
  meth : Method.t;
  path : string list;  (** percent-decoded *)
  reqd : Reqd.t;
  upgrade : Gluten.impl -> unit;
  flow : Eio.Flow.two_way_ty r;
  sw : Switch.t;  (** lasts as long as the connection *)
}

(** Raised by a handler to cut the connection. *)
exception Cut

let json_headers body =
  Headers.of_list [ ("content-type", "application/json"); ("content-length", string_of_int (String.length body)) ]

let json request status value =
  let body = Yojson.Safe.to_string value in
  Reqd.respond_with_string request.reqd (Response.create ~headers:(json_headers body) status) body

let error code = `Assoc [ ("error", `String code) ]
let ok request = json request `OK (`Assoc [ ("ok", `Bool true) ])
let bad_request request = json request `Bad_request (error "bad_request")
let not_found request = json request `Not_found (error "not_found")

(** Answers /healthz and unknown routes. *)
let fallback request =
  match (request.meth, request.path) with
  | `GET, [ "healthz" ] -> ok request
  | _ -> not_found request

(** Returns what has come if the connection breaks. *)
let read_body body =
  let whole, resolver = Promise.create () in
  let buffer = Buffer.create 256 in
  let rec read () =
    Body.Reader.schedule_read body
      ~on_eof:(fun () -> Promise.resolve resolver (Buffer.contents buffer))
      ~on_read:(fun chunk ~off ~len ->
        Buffer.add_string buffer (Bigstringaf.substring chunk ~off ~len);
        read ())
  in
  read ();
  Promise.await whole

(** [None] if the text isn't JSON or [decode] doesn't accept it. *)
let parse_json decode text =
  match Yojson.Safe.from_string text with
  | json -> decode json
  | exception Yojson.Json_error _ -> None

let read_request { reqd; _ } =
  let body = read_body (Reqd.request_body reqd) in
  (* If the client left halfway, [on_error] has already answered. *)
  if Option.is_some (Reqd.response reqd) then raise Cut;
  body

let read_json request decode = parse_json decode (read_request request)

let on_error ?request:_ error start_response =
  let code = match error with `Bad_request -> "bad_request" | `Bad_gateway | `Internal_server_error | `Exn _ -> "internal" in
  let body = Yojson.Safe.to_string (`Assoc [ ("error", `String code) ]) in
  let writer = start_response (json_headers body) in
  Body.Writer.write_string writer body;
  Body.Writer.close writer

let serve_connection handler flow _address =
  Eio.Net.setsockopt flow Eio.Net.Sockopt.TCP_NODELAY true;
  let serve sw =
    let handle_request { Gluten.reqd; upgrade } =
      let { Request.meth; target; _ } = Reqd.request reqd in
      let path = Uri.of_string target |> Uri.path |> String.split_on_char '/' |> List.tl |> List.map Uri.pct_decode in
      let request = { meth; path; reqd; upgrade; flow = (flow :> Eio.Flow.two_way_ty r); sw } in
      Fiber.fork ~sw (fun () ->
          try handler request with
          | (Cut | Eio.Cancel.Cancelled _) as exn -> raise exn
          | exn ->
              traceln "%a" Fmt.exn exn;
              Reqd.report_exn reqd exn)
    in
    let create handler = Server_connection.create ~error_handler:on_error handler in
    let connection = Gluten.Server.create_upgradable ~protocol:(module Server_connection) ~create handle_request in
    Connection.run (module Gluten.Server) connection flow
  in
  try Switch.run serve with Cut -> ()

(** Eio accepts one connection per turn of its scheduler. With one fibre accepting, the last of 800 clients that connected to
    a busy [bid] at once waited 14 seconds. *)
let acceptors = 16

(** Serves on [PORT] in every domain. [start] makes the handler of one of them, whose fibres may live in the given switch. *)
let serve start =
  let port = Option.fold ~none:8080 ~some:int_of_string (Sys.getenv_opt "PORT") in
  Eio_main.run @@ fun env ->
  Switch.run @@ fun sw ->
  let socket = Eio.Net.listen env#net ~sw ~reuse_addr:true ~backlog:4096 (`Tcp (Eio.Net.Ipaddr.V4.any, port)) in
  let serve_domain () =
    Switch.run @@ fun sw ->
    let handler = start ~sw env in
    let accept () = Eio.Net.run_server socket ~on_error:(traceln "%a" Fmt.exn) (serve_connection handler) in
    Fiber.all (List.init acceptors (Fun.const accept))
  in
  for _ = 2 to Domain.recommended_domain_count () do
    Fiber.fork ~sw (fun () -> Eio.Domain_manager.run env#domain_mgr serve_domain)
  done;
  serve_domain ()
