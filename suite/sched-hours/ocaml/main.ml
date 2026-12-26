let screen_count = 12_000
let campaign_count = 60
let window_days = 21

(** From the start of the window to the Sunday of the change. *)
let days_before_change = 13

let minutes_per_day = 1440
let quarter = 15
let march = 3
let october = 10

(** Minutes; [until] is exclusive. Whether they are local or UTC depends on where it is used. *)
type interval = { from : int; until : int }

type zone = { offset : int; has_summer_time : bool }

let zones =
  [|
    { offset = -60; has_summer_time = true };
    { offset = 0; has_summer_time = true };
    { offset = 60; has_summer_time = true };
    { offset = 120; has_summer_time = true };
    { offset = 0; has_summer_time = false };
    { offset = 180; has_summer_time = false };
  |]

(** The day number of a date. Years start in March here, which puts the leap day last. *)
let days_from_civil year month day =
  let year = if month > 2 then year else year - 1 in
  let months_since_march = (month + 9) mod 12 in
  let leap_days = (year / 4) - (year / 100) + (year / 400) in
  (365 * year) + leap_days + (((153 * months_since_march) + 2) / 5) + day - 1 - 719_468

(** The last Sunday of a month with 31 days. *)
let last_sunday year month =
  let last = days_from_civil year month 31 in
  (* 1970-01-01 was a Thursday. *)
  last - ((last + 4) mod 7)

(** When summer time is in force in a year, in UTC. *)
let summer_time year =
  {
    from = (last_sunday year march * minutes_per_day) + 60;
    until = (last_sunday year october * minutes_per_day) + 60;
  }

let contains { from; until } minute = from <= minute && minute < until

(** Moves minutes of the day to a day. *)
let on_day day { from; until } = { from = (day * minutes_per_day) + from; until = (day * minutes_per_day) + until }

let to_utc zone summer local =
  let standard = local - zone.offset in
  let ahead = standard - 60 in
  if not zone.has_summer_time then standard
  else if contains summer ahead then ahead
  else if contains summer standard then
    (* Neither reading is right for a minute that the clocks skip. *)
    summer.from
  else standard

let compare_intervals a b = match Int.compare a.from b.from with 0 -> Int.compare a.until b.until | order -> order

(** Sorts the intervals and joins those that overlap or touch. *)
let normalise intervals =
  let rec join = function
    | a :: b :: rest when b.from <= a.until -> join ({ a with until = Int.max a.until b.until } :: rest)
    | a :: rest -> a :: join rest
    | [] -> []
  in
  join (List.sort compare_intervals intervals)

let to_utc_intervals zone summer locals =
  List.filter_map
    (fun local ->
      let from = to_utc zone summer local.from in
      let until = to_utc zone summer local.until in
      if from < until then Some { from; until } else None)
    locals
  |> normalise

let rec subtract intervals holes =
  match (intervals, holes) with
  | [], _ | _, [] -> intervals
  | { from; _ } :: _, hole :: later_holes when hole.until <= from -> subtract intervals later_holes
  | interval :: later, hole :: _ when interval.until <= hole.from -> interval :: subtract later holes
  | { from; until } :: later, hole :: later_holes ->
      let rest =
        if hole.until < until then subtract ({ from = hole.until; until } :: later) later_holes else subtract later holes
      in
      if from < hole.from then { from; until = hole.from } :: rest else rest

let rec intersect xs ys =
  match (xs, ys) with
  | [], _ | _, [] -> []
  | x :: later_xs, y :: later_ys ->
      let from = Int.max x.from y.from in
      let until = Int.min x.until y.until in
      let rest = if x.until < y.until then intersect later_xs ys else intersect xs later_ys in
      if from < until then { from; until } :: rest else rest

type screen = {
  zone : int;
  hours : interval list array;
      (** opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight *)
}

let draw_quarters rng first count = quarter * (first + Rng.below rng count)

let draw_hours rng style =
  if style = 0 then [ { from = 0; until = minutes_per_day } ]
  else if Rng.below rng 8 = 0 then []
  else
    let from = draw_quarters rng 20 24 in
    let until = draw_quarters rng 72 36 in
    if style <> 4 then [ { from; until } ]
    else
      let lunch = draw_quarters rng 48 8 in
      let back = lunch + draw_quarters rng 1 6 in
      [ { from; until = lunch }; { from = back; until } ]

let draw_screen rng =
  let zone = Rng.below rng (Array.length zones) in
  let style = Rng.below rng 5 in
  { zone; hours = Array.init 7 (fun _ -> draw_hours rng style) }

let availability screen exceptions window_start summer =
  let to_utc = to_utc_intervals zones.(screen.zone) summer in
  let hours_of k = List.map (on_day (window_start + k)) screen.hours.(k mod 7) in
  subtract (to_utc (List.concat (List.init window_days hours_of))) (to_utc exceptions)

type campaign = {
  first_day : int;
  days : int;
  weekdays : int;  (** bit 0 is Monday *)
  dayparts : interval list;
  step : int;  (** it runs on every [step]th screen, from [offset] on *)
  offset : int;
}

let draw_daypart rng =
  let from = draw_quarters rng 0 96 in
  { from; until = from + draw_quarters rng 4 48 }

let draw_campaign rng =
  let first_day = Rng.below rng 14 in
  let days = 1 + Rng.below rng (window_days - first_day) in
  let weekdays = 1 + Rng.below rng 127 in
  let dayparts = List.init (1 + Rng.below rng 2) (fun _ -> draw_daypart rng) in
  let step = 3 + Rng.below rng 8 in
  let offset = Rng.below rng step in
  { first_day; days; weekdays; dayparts; step; offset }

(** When the campaign may run, in UTC, for each zone. *)
let plan_dayparts campaign window_start summer =
  let dayparts_of day =
    if (campaign.weekdays lsr (day mod 7)) land 1 = 0 then [] else List.map (on_day (window_start + day)) campaign.dayparts
  in
  let locals = List.concat (List.init campaign.days (fun k -> dayparts_of (campaign.first_day + k))) in
  Array.map (fun zone -> to_utc_intervals zone summer locals) zones

let draw_exception rng window_start =
  let day = window_start + Rng.below rng window_days in
  if Rng.below rng 3 = 0 then on_day day { from = 0; until = minutes_per_day * (1 + Rng.below rng 3) }
  else
    let from = draw_quarters rng 0 96 in
    on_day day { from; until = from + draw_quarters rng 1 32 }

(** Local times at which the screen is closed although its opening hours say otherwise. *)
let draw_exceptions rng window_start = List.init (Rng.below rng 4) (fun _ -> draw_exception rng window_start)

let () =
  let setup = Rng.create 1 in
  let screens = Array.init screen_count (fun _ -> draw_screen setup) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let year = 2026 + Rng.below rng 20 in
      let change = last_sunday year (if Rng.below rng 2 = 0 then march else october) in
      let window_start = change - days_before_change in
      let summer = summer_time year in
      let campaigns = Array.init campaign_count (fun _ -> draw_campaign rng) in
      let dayparts = Array.map (fun campaign -> plan_dayparts campaign window_start summer) campaigns in
      let hash = Hash.create () in
      let totals = Array.make campaign_count 0 in
      let hash_campaign s screen available c { step; offset; _ } =
        if s mod step = offset then begin
          let slots = intersect available dayparts.(c).(screen.zone) in
          let minutes = List.fold_left (fun sum { from; until } -> sum + until - from) 0 slots in
          Hash.add hash (List.length slots);
          Hash.add hash minutes;
          totals.(c) <- totals.(c) + minutes
        end
      in
      Array.iteri
        (fun s screen ->
          let available = availability screen (draw_exceptions rng window_start) window_start summer in
          List.iter
            (fun { from; until } ->
              Hash.add hash from;
              Hash.add hash until)
            available;
          Array.iteri (hash_campaign s screen available) campaigns)
        screens;
      Array.iter (Hash.add hash) totals;
      Hash.value hash)
