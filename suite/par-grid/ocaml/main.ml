module Task = Domainslib.Task

let steps = 40
let threads = 4
let plate_count = 64
let sample_every = 101

(** Gives each domain a quarter of the rows, and waits for all. *)
let in_bands pool work =
  let rows = Grid.height / threads in
  let work_band t = work (t * rows) ((t + 1) * rows) in
  Task.parallel_for pool ~chunk_size:1 ~start:0 ~finish:(threads - 1) ~body:work_band

let draw_conductivity rng =
  Array.init (Grid.width * Grid.height) (fun _ ->
      let extra = 0.2 *. Rng.float rng in
      0.05 +. extra)

let () =
  let conductivity = draw_conductivity (Rng.create 1) in
  let current = ref (Grid.make ()) in
  let next = ref (Grid.make ()) in
  let row_sums = Array.make Grid.height 0. in
  (* The main domain is the fourth. *)
  let pool = Task.setup_pool ~num_domains:(threads - 1) () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let plates = List.init plate_count (fun _ -> Grid.draw_plate rng) in
      Task.run pool (fun () ->
          in_bands pool (Grid.start !current plates);
          for _ = 1 to steps do
            in_bands pool (Grid.step !current !next conductivity);
            let done_with = !current in
            current := !next;
            next := done_with
          done;
          in_bands pool (Grid.sum_rows !current row_sums));

      let hash = Hash.create () in
      Array.iter (Hash.add_float hash) row_sums;
      for sample = 0 to (Array.length !current - 1) / sample_every do
        Hash.add_float hash !current.(sample * sample_every)
      done;
      Hash.value hash);
  Task.teardown_pool pool
