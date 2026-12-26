let screens = 3000
let per_iteration = 300
let week = 168
let history_hours = 6 * week
let training_hours = 5 * week

type smoothing = { alpha : float; beta : float; gamma : float }
type model = { level : float; trend : float; season : float array }
type forecast = { chosen : int; error : float; hours : float array }

let candidates =
  let combine alpha beta gamma = { alpha; beta; gamma } in
  List.concat_map
    (fun alpha -> List.concat_map (fun beta -> List.map (combine alpha beta) [ 0.1; 0.4 ]) [ 0.; 0.01 ])
    [ 0.05; 0.2; 0.5 ]
  |> Array.of_list

let mean_of_week history first =
  let sum = ref 0. in
  for hour = first to first + week - 1 do
    sum := !sum +. history.(hour)
  done;
  !sum /. Float.of_int week

(** Learns from the first [hours] of the history. *)
let fit history hours { alpha; beta; gamma } =
  let middle = Float.of_int (week - 1) /. 2. in
  let first_mean = mean_of_week history 0 in
  let initial_trend = (mean_of_week history week -. first_mean) /. Float.of_int week in
  let half_week = initial_trend *. middle in
  let deseasoned hour =
    let growth = initial_trend *. (Float.of_int hour -. middle) in
    history.(hour) -. (first_mean +. growth)
  in
  let season = Array.init week deseasoned in
  let level = ref (first_mean +. half_week) in
  let trend = ref initial_trend in
  for t = week to hours - 1 do
    let actual = history.(t) in
    let seasonal = season.(t mod week) in
    let previous = !level in
    let observed_level = alpha *. (actual -. seasonal) in
    let expected_level = (1. -. alpha) *. (previous +. !trend) in
    level := observed_level +. expected_level;
    let observed_trend = beta *. (!level -. previous) in
    let expected_trend = (1. -. beta) *. !trend in
    trend := observed_trend +. expected_trend;
    let observed_season = gamma *. (actual -. !level) in
    let expected_season = (1. -. gamma) *. seasonal in
    season.(t mod week) <- observed_season +. expected_season
  done;
  { level = !level; trend = !trend; season }

let next_week { level; trend; season } =
  Array.mapi
    (fun hour seasonal ->
      let growth = Float.of_int (hour + 1) *. trend in
      Float.max (level +. growth +. seasonal) 0.)
    season

(** Compares the forecast with the history from hour [first] on. *)
let mean_absolute_error forecast history first =
  let sum = ref 0. in
  for hour = 0 to week - 1 do
    sum := !sum +. Float.abs (forecast.(hour) -. history.(first + hour))
  done;
  !sum /. Float.of_int week

let make_forecast history =
  let chosen = ref 0 in
  let error = ref infinity in
  for n = 0 to Array.length candidates - 1 do
    let forecast = next_week (fit history training_hours candidates.(n)) in
    let candidate_error = mean_absolute_error forecast history training_hours in
    if candidate_error < !error then (
      chosen := n;
      error := candidate_error)
  done;
  { chosen = !chosen; error = !error; hours = next_week (fit history history_hours candidates.(!chosen)) }

let draw_normal rng =
  let radius = Float.sqrt (-2. *. Maths.ln (1. -. Rng.float rng)) in
  radius *. Maths.cos (2. *. Maths.pi *. Rng.float rng)

let draw_history (screen : Pool.screen) =
  let rng = Rng.create (10_000 + screen.id) in
  let growth = (Rng.float rng -. 0.3) *. 0.05 in
  let extra_noise = Rng.float rng *. 0.25 in
  let noise = 0.05 +. extra_noise in
  let hourly = Pool.hourly_impressions screen in
  let draw_hour t =
    match hourly.(t mod week) with
    | 0 -> 0.
    | usual ->
        let deviation = noise *. draw_normal rng in
        let grown = 1. +. (growth *. Float.of_int t /. Float.of_int week) in
        let impressions = Float.of_int usual *. grown *. (1. +. deviation) in
        Float.max (Float.floor (impressions +. 0.5)) 0.
  in
  let history = Array.init history_hours draw_hour in
  if Rng.below rng 4 = 0 then (
    let hours = 1 + Rng.below rng 24 in
    let start = Rng.below rng history_hours in
    Array.fill history start (Int.min hours (history_hours - start)) 0.);
  history

let () =
  let histories = Array.concat (List.map draw_history (Array.to_list (Pool.make screens 6))) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let first = Rng.below (Rng.create i) screens in
      for n = 0 to per_iteration - 1 do
        let screen = (first + (n * 7)) mod screens in
        let { chosen; error; hours } = make_forecast (Array.sub histories (screen * history_hours) history_hours) in
        Hash.add hash chosen;
        Hash.add_float hash error;
        Array.iter (Hash.add_float hash) hours
      done;
      Hash.value hash)
