module Task = Domainslib.Task

let screens = 20_000
let history_days = 168
let window_days = 112
let forecast_days = 14
let threads = 4
let weekdays = [| 95; 100; 100; 105; 120; 110; 70 |]

let smoothings : Holt_winters.smoothing array =
  [|
    { alpha = 0.1; gamma = 0.1 };
    { alpha = 0.1; gamma = 0.3 };
    { alpha = 0.3; gamma = 0.1 };
    { alpha = 0.3; gamma = 0.3 };
    { alpha = 0.5; gamma = 0.1 };
    { alpha = 0.5; gamma = 0.3 };
  |]

let test_error history start smoothing =
  let past_days = window_days - forecast_days in
  let model = Holt_winters.fit history start past_days smoothing in
  let error = ref 0. in
  for ahead = 0 to forecast_days - 1 do
    let value = Float.of_int history.(start + past_days + ahead) in
    error := !error +. Float.abs (value -. Holt_winters.predict model ahead)
  done;
  !error

(** The index of the smoothing with the lowest error; the first one on a tie. *)
let find_winner history start =
  let winner = ref 0 in
  let lowest = ref Float.infinity in
  for i = 0 to Array.length smoothings - 1 do
    let error = test_error history start smoothings.(i) in
    if error < !lowest then (
      winner := i;
      lowest := error)
  done;
  !winner

type results = { forecasts : int array;  (** [forecast_days] per screen *) winners : int array }

let forecast_screen history start_day results screen =
  let start = (screen * history_days) + start_day in
  let winner = find_winner history start in
  let model = Holt_winters.fit history start window_days smoothings.(winner) in
  results.winners.(screen) <- winner;
  for ahead = 0 to forecast_days - 1 do
    let plays = Float.to_int (Float.floor (Holt_winters.predict model ahead +. 0.5)) in
    results.forecasts.((screen * forecast_days) + ahead) <- Int.max 0 plays
  done

let draw_history (screen : Pool.screen) =
  let rng = Rng.create screen.id in
  let growth = Rng.below rng 5 - 2 in
  Array.init history_days (fun day ->
      let noise = 80 + Rng.below rng 41 in
      screen.weekly_impressions * weekdays.(day mod 7) * (1000 + (growth * day)) * noise / 70_000_000)

let () =
  let history = Array.concat (List.map draw_history (Array.to_list (Pool.make screens 1))) in
  let results = { forecasts = Array.make (screens * forecast_days) 0; winners = Array.make screens 0 } in
  (* The main domain is the fourth. *)
  let pool = Task.setup_pool ~num_domains:(threads - 1) () in
  Bench.run (fun i ->
      let start_day = i mod (history_days - window_days) in
      let share = screens / threads in
      let forecast_block t =
        for screen = t * share to ((t + 1) * share) - 1 do
          forecast_screen history start_day results screen
        done
      in
      Task.run pool (fun () -> Task.parallel_for pool ~chunk_size:1 ~start:0 ~finish:(threads - 1) ~body:forecast_block);
      let hash = Hash.create () in
      Array.iter (Hash.add hash) results.forecasts;
      Array.iter (Hash.add hash) results.winners;
      Hash.value hash);
  Task.teardown_pool pool
