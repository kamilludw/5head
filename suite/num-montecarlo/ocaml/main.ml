let campaign_count = 16
let path_count = 1000
let weekdays = [| 0.9; 0.95; 1.; 1.05; 1.2; 1.1; 0.8 |]
let percentiles = [ 10; 50; 90 ]

type campaign = {
  days : int;
  breaks : float;  (** Ad breaks on offer on an average day. *)
  win_rate : float;
  outage_rate : float;
  goal : int;
  daily_cap : int;
}

type path = {
  weekly : int array;  (** Plays delivered by the end of each week. *)
  finished_on : int option;  (** The day on which the goal was reached, from 1. *)
}

type forecast = { weekly_percentiles : int list; on_goal : int; finishing_days : int; mean : float; deviation : float }

(** From [low] to before [low + size]. *)
let draw_between rng low size =
  let offset = Rng.float rng *. size in
  low +. offset

let draw_campaign rng =
  let days = 7 * (1 + Rng.below rng 4) in
  let breaks = draw_between rng 6. 20. in
  let win_rate = draw_between rng 0.2 0.4 in
  let outage_rate = draw_between rng 0. 0.05 in
  let ambition = draw_between rng 0.8 0.3 in
  let goal = Float.to_int (Float.of_int days *. breaks *. win_rate *. ambition) in
  let daily_cap = Float.to_int (Float.ceil (Float.of_int goal *. 1.5 /. Float.of_int days)) in
  { days; breaks; win_rate; outage_rate; goal; daily_cap }

let poisson rng mean =
  let limit = Maths.exp (-.mean) in
  let product = ref (Rng.float rng) in
  let count = ref 0 in
  while !product > limit do
    product := !product *. Rng.float rng;
    incr count
  done;
  !count

let power base exponent =
  let result = ref 1. in
  let square = ref base in
  let n = ref exponent in
  while !n > 0 do
    if !n land 1 = 1 then result := !result *. !square;
    square := !square *. !square;
    n := !n / 2
  done;
  !result

(** The number of successes in [n] trials, by inversion. *)
let binomial rng n p =
  let odds = p /. (1. -. p) in
  let chance = ref (power (1. -. p) n) in
  let u = ref (Rng.float rng) in
  let successes = ref 0 in
  while !u > !chance && !successes < n do
    u := !u -. !chance;
    incr successes;
    chance := !chance *. ((Float.of_int (n + 1) *. odds /. Float.of_int !successes) -. odds)
  done;
  !successes

(** The plays of a day, by a campaign that has delivered so many before. *)
let simulate_day rng campaign demand day delivered =
  let outage = Rng.float rng < campaign.outage_rate in
  let mean = campaign.breaks *. weekdays.(day mod 7) *. demand in
  let offered = poisson rng (if outage then mean *. 0.25 else mean) in
  let is_behind = delivered * campaign.days < campaign.goal * day in
  let rate = if is_behind then Float.min 0.95 (campaign.win_rate *. 1.3) else campaign.win_rate in
  let won = binomial rng offered rate in
  Int.min (Int.min won campaign.daily_cap) (campaign.goal - delivered)

let simulate rng campaign =
  let demand = draw_between rng 0.75 0.5 in
  let weekly = Array.make (campaign.days / 7) 0 in
  let finished_on = ref None in
  let delivered = ref 0 in
  for day = 0 to campaign.days - 1 do
    if !delivered < campaign.goal then (
      delivered := !delivered + simulate_day rng campaign demand day !delivered;
      if !delivered = campaign.goal then finished_on := Some (day + 1));
    if day mod 7 = 6 then weekly.(day / 7) <- !delivered
  done;
  { weekly; finished_on = !finished_on }

let percentiles_of week paths =
  let sorted = Array.map (fun path -> path.weekly.(week)) paths in
  Array.fast_sort Int.compare sorted;
  List.map (fun percentile -> sorted.((path_count * percentile / 100) - 1)) percentiles

let forecast rng campaign =
  let paths = Array.init path_count (fun _ -> simulate rng campaign) in
  let weeks = campaign.days / 7 in
  let plays_of path = path.weekly.(weeks - 1) in
  let plays = Array.fold_left (fun sum path -> sum + plays_of path) 0 paths in
  let mean = Float.of_int plays /. Float.of_int path_count in
  let add_square sum path =
    let deviation = Float.of_int (plays_of path) -. mean in
    let square = deviation *. deviation in
    sum +. square
  in
  let finishes = List.filter_map (fun path -> path.finished_on) (Array.to_list paths) in
  {
    weekly_percentiles = List.concat (List.init weeks (fun week -> percentiles_of week paths));
    on_goal = List.length finishes;
    finishing_days = List.fold_left ( + ) 0 finishes;
    mean;
    deviation = Float.sqrt (Array.fold_left add_square 0. paths /. Float.of_int path_count);
  }

let () =
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to campaign_count do
        let campaign = draw_campaign rng in
        let { weekly_percentiles; on_goal; finishing_days; mean; deviation } = forecast rng campaign in
        Hash.add hash campaign.goal;
        List.iter (Hash.add hash) weekly_percentiles;
        Hash.add hash on_goal;
        Hash.add hash finishing_days;
        Hash.add_float hash mean;
        Hash.add_float hash deviation
      done;
      Hash.value hash)
