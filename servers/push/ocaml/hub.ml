(* The clients of every domain, and what each has yet to be sent. *)

open Eio.Std

type client = { queue : string Eio.Stream.t; drop : unit Promise.u }
type t = { mutex : Mutex.t; clients : (int, client) Hashtbl.t; mutable next_id : int }

(** How many messages a slow client may fall behind before it is dropped. *)
let queue_length = 16

let create () = { mutex = Mutex.create (); clients = Hashtbl.create 1024; next_id = 0 }

let join hub client =
  Mutex.protect hub.mutex @@ fun () ->
  let id = hub.next_id in
  hub.next_id <- id + 1;
  Hashtbl.replace hub.clients id client;
  id

let leave hub id = Mutex.protect hub.mutex (fun () -> Hashtbl.remove hub.clients id)

(** Hands every broadcast to [send], which returns once it is sent. Returns only if the client is too slow. *)
let subscribe hub send =
  (* Unbounded, so that [broadcast] never waits while it holds the lock. *)
  let queue = Eio.Stream.create max_int in
  let dropped, drop = Promise.create () in
  let id = join hub { queue; drop } in
  Fun.protect ~finally:(fun () -> leave hub id) @@ fun () ->
  let rec forward () =
    send (Eio.Stream.take queue);
    forward ()
  in
  Fiber.first forward (fun () -> Promise.await dropped)

let broadcast hub message =
  Mutex.protect hub.mutex @@ fun () ->
  let send _ { queue; drop } =
    if Eio.Stream.length queue < queue_length then Eio.Stream.add queue message
    else ignore (Promise.try_resolve drop () : bool)
  in
  Hashtbl.iter send hub.clients
