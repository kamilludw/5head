(* Additive, with a season of 7 days. The history of all screens is one array, so a series is a place in it. *)

let trend_smoothing = 0.02

type smoothing = { alpha : float; gamma : float }
type model = { level : float; trend : float; season : float array; days : int }

let mean_of_week (history : int array) start =
  let sum = ref 0 in
  for day = start to start + 6 do
    sum := !sum + history.(day)
  done;
  Float.of_int !sum /. 7.

(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)

(** Fits the [days] values from [start] on. *)
let fit (history : int array) start days { alpha; gamma } =
  let first_level = mean_of_week history start in
  let level = ref first_level in
  let trend = ref ((mean_of_week history (start + 7) -. first_level) /. 7.) in
  let season = Array.init 7 (fun day -> Float.of_int history.(start + day) -. first_level) in
  for day = 7 to days - 1 do
    let value = Float.of_int history.(start + day) in
    let seasonal = season.(day mod 7) in
    let before = !level in
    let new_level = alpha *. (value -. seasonal) in
    let old_level = (1. -. alpha) *. (before +. !trend) in
    level := new_level +. old_level;
    let new_trend = trend_smoothing *. (!level -. before) in
    let old_trend = (1. -. trend_smoothing) *. !trend in
    trend := new_trend +. old_trend;
    let new_seasonal = gamma *. (value -. !level) in
    let old_seasonal = (1. -. gamma) *. seasonal in
    season.(day mod 7) <- new_seasonal +. old_seasonal
  done;
  { level = !level; trend = !trend; season; days }

(** [ahead] is 0 for the first day after the ones the model was fitted to. *)
let predict model ahead =
  let growth = Float.of_int (ahead + 1) *. model.trend in
  model.level +. growth +. model.season.((model.days + ahead) mod 7)
