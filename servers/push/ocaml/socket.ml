(* A WebSocket: echoes what its client sends and forwards every broadcast. *)

open Eio.Std
open Httpun_ws

let sha1 text = Digestif.SHA1.(to_raw_string (digest_string text))

(** Returns once the message is sent. *)
let send socket message =
  if not (Wsd.is_closed socket) then begin
    Wsd.send_bytes socket ~kind:`Text (Bytes.of_string message) ~off:0 ~len:(String.length message);
    Connection.await (Wsd.flushed socket)
  end

let pong socket text =
  let len = String.length text in
  Wsd.send_pong socket ~application_data:{ buffer = Bigstringaf.of_string text ~off:0 ~len; off = 0; len }

let read_payload payload finish =
  let buffer = Buffer.create 128 in
  let rec read () =
    Payload.schedule_read payload
      ~on_eof:(fun () -> finish (Buffer.contents buffer))
      ~on_read:(fun chunk ~off ~len ->
        Buffer.add_string buffer (Bigstringaf.substring chunk ~off ~len);
        read ())
  in
  read ()

(** Runs in the fibre that reads the socket, so nothing more is read until the echo is sent. *)
let echo frames socket =
  let message = Buffer.create 128 in
  let add_fragment ~is_fin text =
    Buffer.add_string message text;
    if is_fin then begin
      let whole = Buffer.contents message in
      Buffer.clear message;
      send socket whole
    end
  in
  let frame ~opcode ~is_fin ~len:_ payload =
    incr frames;
    read_payload payload @@ fun text ->
    if not (Wsd.is_closed socket) then
      match opcode with
      | `Text | `Binary | `Continuation -> add_fragment ~is_fin text
      | `Ping -> pong socket text
      | `Connection_close -> Wsd.close ~code:`Normal_closure socket
      | `Pong | `Other _ -> ()
  in
  { Websocket_connection.frame; eof = (fun ?error:_ () -> Wsd.close socket) }

(** httpun-ws hands over one frame per read, even if several have arrived. This one asks until no frame is left. *)
let runtime frames : (module Gluten.RUNTIME with type t = Server_connection.t) =
  (module struct
    include Server_connection

    let rec next_read_operation connection =
      let before = !frames in
      match Server_connection.next_read_operation connection with
      | `Read when !frames > before -> next_read_operation connection
      | operation -> operation
  end)

let accept hub (request : Web.request) =
  let start () =
    let frames = ref 0 in
    let handle socket =
      Fiber.fork_daemon ~sw:request.sw (fun () ->
          Hub.subscribe hub (send socket);
          raise Web.Cut);
      echo frames socket
    in
    request.upgrade (Gluten.make (runtime frames) (Server_connection.create_websocket handle))
  in
  match Handshake.respond_with_upgrade ~sha1 request.reqd start with
  | Ok () -> ()
  | Error _ -> Web.bad_request request
