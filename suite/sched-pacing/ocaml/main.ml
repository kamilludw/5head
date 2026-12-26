let flight_days = 28
let campaign_count = 120
let gain = 2.
let max_correction = 0.2
let min_rate = 0.25
let max_rate = 4.

(** What a screen is expected to deliver, by hour of the week and by day of the week. *)
type forecast = { hours : int array; days : int array }

(** Set by the daily replan and steered every hour. *)
type pace = { mutable aim : float; mutable rate : float }

type campaign = {
  countries : string list;
  category : int;
  first_day : int;
  last_day : int;
  goal : int;
  pace : pace;
  mutable served : int;
  mutable served_today : int;
  mutable reachable : int;  (** forecast for today of the screens it can use *)
}

(** What campaigns want from one screen today; an index stands for the same campaign in all three. *)
type lines = { campaigns : campaign array; quotas : float array; asked : float array }

(** Other buyers take [taken] of a country's impressions before hour [until]. *)
type spike = { until : int; taken : float }

module By_country = Hashtbl.Make (String)

type network = {
  pool : Pool.screen array;
  forecasts : forecast array;
  all_campaigns : campaign array;
  eligible : campaign list array;  (** the campaigns that may run on each screen *)
  mutable lines : lines array;
  down_until : int array;  (** first hour at which each screen is up again *)
  spikes : spike By_country.t;
}

let forecast_of screen =
  let hours = Pool.hourly_impressions screen in
  { hours; days = Array.init 7 (fun day -> Array.fold_left ( + ) 0 (Array.sub hours (24 * day) 24)) }

let may_run countries category (screen : Pool.screen) =
  List.exists (String.equal screen.country) countries && (screen.blocked_categories lsr category) land 1 = 0

let is_in_flight campaign day = campaign.first_day <= day && day <= campaign.last_day

let draw_campaign rng pool forecasts =
  let countries = List.init 3 (fun _ -> Pool.countries.(Rng.below rng 12)) in
  let category = Rng.below rng Pool.category_count in
  let first_day = Rng.below rng (flight_days - 6) in
  let last_day = first_day + 6 + Rng.below rng (flight_days - 6 - first_day) in
  let percent = 1 + Rng.below rng 8 in
  let supply = ref 0 in
  Array.iteri
    (fun s screen ->
      if may_run countries category screen then
        for day = first_day to last_day do
          supply := !supply + forecasts.(s).days.(day mod 7)
        done)
    pool;
  {
    countries;
    category;
    first_day;
    last_day;
    goal = !supply * percent / 100;
    pace = { aim = 0.; rate = 1. };
    served = 0;
    served_today = 0;
    reachable = 0;
  }

let make_network pool forecasts all_campaigns =
  let candidates = Array.to_list all_campaigns in
  {
    pool;
    forecasts;
    all_campaigns;
    eligible = Array.map (fun screen -> List.filter (fun c -> may_run c.countries c.category screen) candidates) pool;
    lines = [||];
    down_until = Array.make (Array.length pool) 0;
    spikes = By_country.create 12;
  }

let disturb network rng hour =
  if Rng.below rng 2 = 0 then begin
    let screen = Rng.below rng (Array.length network.pool) in
    network.down_until.(screen) <- hour + 4 + Rng.below rng 60
  end;
  if Rng.below rng 24 = 0 then begin
    let country = Pool.countries.(Rng.below rng 12) in
    let until = hour + 3 + Rng.below rng 10 in
    let extra = Rng.float rng *. 0.5 in
    By_country.replace network.spikes country { until; taken = 0.4 +. extra }
  end

let replan network day =
  let weekday = day mod 7 in
  Array.iter
    (fun c ->
      if is_in_flight c day then begin
        c.pace.aim <- Float.of_int (Int.max 0 (c.goal - c.served)) /. Float.of_int (c.last_day - day + 1);
        c.pace.rate <- 1.;
        c.served_today <- 0;
        c.reachable <- 0
      end)
    network.all_campaigns;
  let wants c = c.pace.aim > 0. && is_in_flight c day in
  let wanted s eligible = if network.down_until.(s) > day * 24 then [||] else Array.of_list (List.filter wants eligible) in
  let campaigns_by_screen = Array.mapi wanted network.eligible in
  Array.iteri
    (fun s campaigns ->
      let expected = network.forecasts.(s).days.(weekday) in
      Array.iter (fun c -> c.reachable <- c.reachable + expected) campaigns)
    campaigns_by_screen;
  network.lines <-
    Array.mapi
      (fun s campaigns ->
        let expected = Float.of_int network.forecasts.(s).days.(weekday) in
        let quotas = Array.map (fun c -> c.pace.aim *. expected /. Float.of_int c.reachable) campaigns in
        { campaigns; quotas; asked = Array.make (Array.length campaigns) 0. })
      campaigns_by_screen

(** What other buyers leave of the impressions expected on a screen. *)
let supply network s hour expected =
  match By_country.find_opt network.spikes network.pool.(s).country with
  | Some { until; taken } when until > hour -> Float.floor (expected *. (1. -. taken))
  | _ -> expected

let serve_screen network s hour { campaigns; quotas; asked } =
  let { hours; days } = network.forecasts.(s) in
  let expected = Float.of_int hours.(hour mod 168) in
  if expected > 0. && Array.length campaigns > 0 && network.down_until.(s) <= hour then begin
    let supply = supply network s hour expected in
    let share_of_day = expected /. Float.of_int days.(hour / 24 mod 7) in
    let total = ref 0. in
    for l = 0 to Array.length campaigns - 1 do
      let ask = quotas.(l) *. share_of_day *. campaigns.(l).pace.rate in
      asked.(l) <- ask;
      total := !total +. ask
    done;
    let scale = if !total > supply then supply /. !total else 1. in
    for l = 0 to Array.length campaigns - 1 do
      let c = campaigns.(l) in
      c.served_today <- c.served_today + Float.to_int (asked.(l) *. scale)
    done
  end

let serve network hour = Array.iteri (fun s lines -> serve_screen network s hour lines) network.lines
let clamp low high x = if x < low then low else if x > high then high else x

let steer network day share_of_day =
  Array.iter
    (fun c ->
      if c.pace.aim > 0. && is_in_flight c day then begin
        let planned = c.pace.aim *. share_of_day in
        let behind = (planned -. Float.of_int c.served_today) /. c.pace.aim in
        let correction = clamp (-.max_correction) max_correction (gain *. behind) in
        c.pace.rate <- clamp min_rate max_rate (c.pace.rate *. (1. +. correction))
      end)
    network.all_campaigns

let () =
  let pool = Pool.make 650 4 in
  let forecasts = Array.map forecast_of pool in
  let network_forecast = Array.init 168 (fun hour -> Array.fold_left (fun sum f -> sum + f.hours.(hour)) 0 forecasts) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let campaigns = Array.init campaign_count (fun _ -> draw_campaign rng pool forecasts) in
      let network = make_network pool forecasts campaigns in
      for day = 0 to flight_days - 1 do
        replan network day;
        let today = Array.sub network_forecast (day mod 7 * 24) 24 in
        let whole_day = Array.fold_left ( + ) 0 today in
        let so_far = ref 0 in
        for h = 0 to 23 do
          let hour = (day * 24) + h in
          disturb network rng hour;
          serve network hour;
          so_far := !so_far + today.(h);
          steer network day (Float.of_int !so_far /. Float.of_int whole_day)
        done;
        Array.iter
          (fun c ->
            if is_in_flight c day then begin
              c.served <- c.served + c.served_today;
              Hash.add hash c.served;
              Hash.add_float hash c.pace.rate
            end)
          campaigns
      done;
      Array.iter
        (fun c ->
          Hash.add hash c.goal;
          Hash.add hash (Int.max 0 (c.goal - c.served)))
        campaigns;
      Hash.value hash)
