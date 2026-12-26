open Eio.Std

let screens = 10_000
let permits = 64
let queue_capacity = 128
let collectors = 16
let parts = 4

type report = { screen : int; state : int }
type outcome = { screen : int; value : int }

let mix a b =
  let x = (a lxor b) * 0x9e3779b1 land 0xffffffff in
  x lxor (x lsr 15)

let step state word =
  Fiber.yield ();
  mix state word

(** [None] in the queue tells one collector that no more reports come. *)
let probe base permits queue screen =
  Eio.Semaphore.acquire permits;
  let start = mix base screen in
  let state = ref start in
  for n = 0 to 2 + (start mod 4) do
    state := step !state n
  done;
  Eio.Semaphore.release permits;
  Eio.Stream.add queue (Some { screen; state = !state })

let compute_part state part =
  let first = step (mix state part) 0 in
  step first 1

let compute_value state =
  Switch.run (fun sw ->
      List.init parts (fun part -> Fiber.fork_promise ~sw (fun () -> compute_part state part))
      |> List.fold_left (fun value part -> mix value (Promise.await_exn part)) state)

let collect queue =
  let rec go outcomes =
    match Eio.Stream.take queue with
    | None -> outcomes
    | Some { screen; state } -> go ({ screen; value = compute_value state } :: outcomes)
  in
  go []

let iterate i =
  let base = Rng.next (Rng.create i) in
  let permits = Eio.Semaphore.make permits in
  let queue = Eio.Stream.create queue_capacity in
  let values = Array.make screens 0 in
  Switch.run (fun sw ->
      let collecting = List.init collectors (fun _ -> Fiber.fork_promise ~sw (fun () -> collect queue)) in
      Switch.run (fun sw ->
          for screen = 0 to screens - 1 do
            Fiber.fork ~sw (fun () -> probe base permits queue screen)
          done);
      for _ = 1 to collectors do
        Eio.Stream.add queue None
      done;
      let store { screen; value } = values.(screen) <- value in
      List.iter (fun outcomes -> List.iter store (Promise.await_exn outcomes)) collecting);
  let hash = Hash.create () in
  Array.iter (Hash.add hash) values;
  Hash.value hash

let () = Eio_main.run (fun _ -> Bench.run iterate)
