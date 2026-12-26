(* Shared by all domains. Times are nanoseconds on the monotonic clock. *)

type t = { mutex : Mutex.t; mutable failures : int; mutable open_until : int64 }

let failures_to_open = 10
let open_for = 1_000_000_000L
let create () = { mutex = Mutex.create (); failures = 0; open_until = 0L }

let allows breaker =
  Mutex.protect breaker.mutex (fun () -> Int64.unsigned_compare (Mtime_clock.now_ns ()) breaker.open_until >= 0)

let record breaker ~succeeded =
  Mutex.protect breaker.mutex @@ fun () ->
  if succeeded then breaker.failures <- 0
  else begin
    breaker.failures <- breaker.failures + 1;
    if breaker.failures >= failures_to_open then breaker.open_until <- Int64.add (Mtime_clock.now_ns ()) open_for
  end
