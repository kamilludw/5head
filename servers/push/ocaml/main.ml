open Eio.Std
open Httpun

let event_headers =
  Headers.of_list [ ("content-type", "text/event-stream"); ("cache-control", "no-cache"); ("transfer-encoding", "chunked") ]

let send_event writer message =
  Body.Writer.write_string writer ("data: " ^ message ^ "\n\n");
  match Connection.await (Body.Writer.flush writer) with `Written -> () | `Closed -> raise Web.Cut

(** Returns once the client has gone. While a response is being sent, httpun reads nothing. *)
let await_leave flow =
  let ignored = Cstruct.create 1 in
  try
    while true do
      ignore (Eio.Flow.single_read flow ignored : int)
    done
  with End_of_file | Eio.Io _ -> ()

let events hub (request : Web.request) =
  let response = Response.create ~headers:event_headers `OK in
  let writer = Reqd.respond_with_streaming ~flush_headers_immediately:true request.reqd response in
  Fiber.first (fun () -> Hub.subscribe hub (send_event writer)) (fun () -> await_leave request.flow);
  raise Web.Cut

let handle hub (request : Web.request) =
  match (request.meth, request.path) with
  | `GET, [ "ws" ] -> Socket.accept hub request
  | `GET, [ "events" ] -> events hub request
  | `POST, [ "broadcast" ] ->
      Hub.broadcast hub (Web.read_request request);
      Web.ok request
  | _ -> Web.fallback request

let () =
  let hub = Hub.create () in
  Web.serve (fun ~sw:_ _env -> handle hub)
