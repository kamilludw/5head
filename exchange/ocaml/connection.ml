(* Runs an HTTP connection over its socket. httpun-eio does so too, but there each pause between requests deepens the
   stack, so a kept-alive connection takes more memory with every request. *)

open Eio.Std
open Httpun

(** Waits until the function given to [register] is called. *)
let await register =
  let ready, resolver = Promise.create () in
  register (Promise.resolve resolver);
  Promise.await ready

let run connection flow =
  let buffer = Gluten.Buffer.create Config.default.read_buffer_size in
  let receive bytes ~off ~len finish = finish (Eio.Flow.single_read flow (Cstruct.of_bigarray bytes ~off ~len)) in
  let read () =
    match Gluten.Buffer.put buffer ~f:receive ignore with
    | () -> ignore (Gluten.Buffer.get buffer ~f:(Server_connection.read connection) : int)
    | exception (End_of_file | Eio.Io _) ->
        ignore (Gluten.Buffer.get buffer ~f:(Server_connection.read_eof connection) : int)
  in
  let write slices =
    let buffers = List.map (fun { Faraday.buffer; off; len } -> Cstruct.of_bigarray buffer ~off ~len) slices in
    match Eio.Flow.write flow buffers with
    | () -> `Ok (Cstruct.lenv buffers)
    | exception Eio.Io _ -> `Closed
  in
  let rec read_loop () =
    match Server_connection.next_read_operation connection with
    | `Read ->
        read ();
        read_loop ()
    | `Yield ->
        await (Server_connection.yield_reader connection);
        read_loop ()
    | `Close -> ()
  in
  let rec write_loop () =
    match Server_connection.next_write_operation connection with
    | `Write slices -> (
        match write slices with
        | `Ok _ as written ->
            Server_connection.report_write_result connection written;
            write_loop ()
        | `Closed -> Server_connection.report_write_result connection `Closed)
    | `Yield ->
        await (Server_connection.yield_writer connection);
        write_loop ()
    | `Close _ -> ()
  in
  let guard loop =
    try loop () with
    | Eio.Cancel.Cancelled _ as exn -> raise exn
    | exn -> Server_connection.report_exn connection exn
  in
  (* The connection is over once there is nothing left to write. *)
  Fiber.first
    (fun () -> guard write_loop)
    (fun () ->
      guard read_loop;
      Fiber.await_cancel ())
