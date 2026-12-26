(* Requests, answers and the server. *)

open Eio.Std
open Httpun

type request = { meth : Method.t; path : string list; uri : Uri.t; reqd : Reqd.t }

type response =
  | Json of Status.t * Yojson.Safe.t
  | Csv of ((string -> unit) -> unit)  (** is given what sends a chunk *)

type error =
  | Bad_request
  | Unauthorized
  | Forbidden
  | Not_found
  | Name_taken
  | Market_closed
  | Order_not_open
  | Insufficient_funds

exception Rejected of error

let reject error = raise (Rejected error)

let describe : error -> Status.t * string = function
  | Bad_request -> (`Bad_request, "bad_request")
  | Unauthorized -> (`Unauthorized, "unauthorized")
  | Forbidden -> (`Forbidden, "forbidden")
  | Not_found -> (`Not_found, "not_found")
  | Name_taken -> (`Conflict, "name_taken")
  | Market_closed -> (`Conflict, "market_closed")
  | Order_not_open -> (`Conflict, "order_not_open")
  | Insufficient_funds -> (`Code 422, "insufficient_funds")

(* Input *)

let header request name = Headers.get (Reqd.request request.reqd).headers name

let path_id text = match Auth.parse_id text with Some id -> id | None -> reject Not_found
let query request name = Uri.get_query_param request.uri name

let query_int request name ~default ~min ~max =
  match query request name with
  | None -> default
  | Some text -> ( match Auth.parse_digits text with Some n when n >= min && n <= max -> n | _ -> reject Bad_request)

(** Raised where a request can't go on because its client has gone. *)
exception Client_left

let read_body { reqd; _ } =
  let buffer = Buffer.create 256 in
  let read_all finish =
    let rec read () =
      Body.Reader.schedule_read (Reqd.request_body reqd) ~on_eof:finish ~on_read:(fun chunk ~off ~len ->
          Buffer.add_string buffer (Bigstringaf.substring chunk ~off ~len);
          read ())
    in
    read ()
  in
  Connection.await read_all;
  (* If the client left halfway, [on_error] has already answered. *)
  if Option.is_some (Reqd.response reqd) then raise Client_left;
  Buffer.contents buffer

type json = (string * Yojson.Safe.t) list

let read_json request : json =
  match Yojson.Safe.from_string (read_body request) with
  | `Assoc fields -> fields
  | _ | (exception Yojson.Json_error _) -> reject Bad_request

let string_field (json : json) name =
  match List.assoc_opt name json with Some (`String text) -> text | _ -> reject Bad_request

let int_field (json : json) name ~min ~max =
  match List.assoc_opt name json with Some (`Int n) when n >= min && n <= max -> n | _ -> reject Bad_request

let outcome_field json name =
  match Rules.outcome_of_string (string_field json name) with Some outcome -> outcome | None -> reject Bad_request

(* Output *)

let json_headers body =
  Headers.of_list [ ("content-type", "application/json"); ("content-length", string_of_int (String.length body)) ]

let error_body code = Yojson.Safe.to_string (`Assoc [ ("error", `String code) ])

let send_json reqd status body = Reqd.respond_with_string reqd (Response.create ~headers:(json_headers body) status) body

let send_csv reqd produce =
  let headers = Headers.of_list [ ("content-type", "text/csv"); ("transfer-encoding", "chunked") ] in
  let writer = Reqd.respond_with_streaming reqd (Response.create ~headers `OK) in
  let send chunk =
    Body.Writer.write_string writer chunk;
    match Connection.await (Body.Writer.flush writer) with `Written -> () | `Closed -> raise Client_left
  in
  produce send;
  Body.Writer.close writer

(* The server *)

let on_error ?request:_ error start_response =
  let code = match error with `Bad_request -> "bad_request" | `Bad_gateway | `Internal_server_error | `Exn _ -> "internal" in
  let body = error_body code in
  let writer = start_response (json_headers body) in
  Body.Writer.write_string writer body;
  Body.Writer.close writer

let answer handle reqd =
  let { Request.meth; target; _ } = Reqd.request reqd in
  let uri = Uri.of_string target in
  let path = Uri.path uri |> String.split_on_char '/' |> List.tl |> List.map Uri.pct_decode in
  try
    match handle { meth; path; uri; reqd } with
    | Json (status, body) -> send_json reqd status (Yojson.Safe.to_string body)
    | Csv produce -> send_csv reqd produce
  with
  | Rejected error ->
      let status, code = describe error in
      send_json reqd status (error_body code)
  | Client_left -> ()
  | Eio.Cancel.Cancelled _ as exn -> raise exn
  | exn ->
      traceln "%a" Fmt.exn exn;
      (* Answers 500, or cuts the connection if the answer has begun. *)
      Reqd.report_exn reqd exn

(** Serves in every domain. [start] makes the handler. *)
let serve ~port start =
  Eio_main.run @@ fun env ->
  Switch.run @@ fun sw ->
  let socket = Eio.Net.listen env#net ~sw ~reuse_addr:true ~backlog:4096 (`Tcp (Eio.Net.Ipaddr.V4.any, port)) in
  let handle = start ~sw env in
  let serve_connection flow _address =
    Eio.Net.setsockopt flow Eio.Net.Sockopt.TCP_NODELAY true;
    Switch.run @@ fun sw ->
    let on_request reqd = Fiber.fork ~sw (fun () -> answer handle reqd) in
    Connection.run (Server_connection.create ~error_handler:on_error on_request) flow
  in
  Eio.Net.run_server socket serve_connection
    ~additional_domains:(env#domain_mgr, Domain.recommended_domain_count () - 1)
    ~on_error:(traceln "%a" Fmt.exn)
