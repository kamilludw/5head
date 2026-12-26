(* Runs either end of a connection over its socket. gluten-eio does so too, but there each pause between requests deepens
   the stack, so a kept-alive connection takes more memory with every request. *)

open Eio.Std

(** Waits until the function given to [register] is called. *)
let await register =
  let ready, resolver = Promise.create () in
  register (Promise.resolve resolver);
  Promise.await ready

let run (type t) (module Runtime : Gluten.RUNTIME with type t = t) (connection : t) flow =
  let buffer = Gluten.Buffer.create Httpun.Config.default.read_buffer_size in
  let receive bytes ~off ~len finish = finish (Eio.Flow.single_read flow (Cstruct.of_bigarray bytes ~off ~len)) in
  let read () =
    match Gluten.Buffer.put buffer ~f:receive ignore with
    | () -> ignore (Gluten.Buffer.get buffer ~f:(Runtime.read connection) : int)
    | exception (End_of_file | Eio.Io _) ->
        (* What is still in the buffer is the start of something that never came. httpun-ws would try to parse it for ever. *)
        ignore (Runtime.read_eof connection Bigstringaf.empty ~off:0 ~len:0 : int)
  in
  let write slices =
    let buffers = List.map (fun { Faraday.buffer; off; len } -> Cstruct.of_bigarray buffer ~off ~len) slices in
    match Eio.Flow.write flow buffers with
    | () -> `Ok (Cstruct.lenv buffers)
    | exception Eio.Io _ -> `Closed
  in
  let rec read_loop () =
    match Runtime.next_read_operation connection with
    | `Read ->
        read ();
        read_loop ()
    | `Yield ->
        await (Runtime.yield_reader connection);
        read_loop ()
    | `Close -> ()
  in
  let rec write_loop () =
    match Runtime.next_write_operation connection with
    | `Write slices -> (
        match write slices with
        | `Ok _ as written ->
            Runtime.report_write_result connection written;
            write_loop ()
        | `Closed -> Runtime.report_write_result connection `Closed)
    | `Yield ->
        await (Runtime.yield_writer connection);
        write_loop ()
    | `Close _ -> ()
  in
  let guard loop =
    try loop () with
    | Eio.Cancel.Cancelled _ as exn -> raise exn
    | exn -> Runtime.report_exn connection exn
  in
  (* The connection is over once there is nothing left to write. *)
  Fiber.first
    (fun () -> guard write_loop)
    (fun () ->
      guard read_loop;
      Fiber.await_cancel ())
