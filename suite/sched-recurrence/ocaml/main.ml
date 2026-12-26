module Days = Set.Make (Int)

let minutes_per_day = 1440

(* --- Dates. Days are counted from 1970-01-01, months from January of year 0, so that intervals can be added to them. *)

let sunday = 6
let march = 3
let october = 10
let month_index year month = (year * 12) + month - 1

(** The day number of the first of the month. Years start in March here, which puts the leap day last. *)
let first_of_month index =
  let year = (index - 2) / 12 in
  let months_since_march = (index - 2) mod 12 in
  let days_before_month = ((153 * months_since_march) + 2) / 5 in
  (365 * year) + (year / 4) - (year / 100) + (year / 400) + days_before_month - 719_468

(** The month that a day is in; the inverse of [first_of_month]. *)
let month_of day =
  let era = (day + 719_468) / 146_097 in
  let day_of_era = (day + 719_468) mod 146_097 in
  let year_of_era = (day_of_era - (day_of_era / 1460) + (day_of_era / 36_524) - (day_of_era / 146_096)) / 365 in
  let day_of_year = day_of_era - ((365 * year_of_era) + (year_of_era / 4) - (year_of_era / 100)) in
  let months_since_march = ((5 * day_of_year) + 2) / 153 in
  (((era * 400) + year_of_era) * 12) + months_since_march + 2

(** 0 is Monday. *)
let weekday_of day = (day + 3) mod 7

let last_weekday_of_month month weekday =
  let last = first_of_month (month + 1) - 1 in
  last - ((weekday_of last - weekday + 7) mod 7)

type zone = { offset : int; has_summer_time : bool }

let is_summer_time minute =
  let year = month_of (minute / minutes_per_day) / 12 in
  let change month = (last_weekday_of_month (month_index year month) sunday * minutes_per_day) + 60 in
  change march <= minute && minute < change october

let to_utc zone local_minute =
  let standard = local_minute - zone.offset in
  if zone.has_summer_time && is_summer_time (standard - 60) then standard - 60 else standard

let draw_zone rng =
  let offset = 30 * (Rng.below rng 49 - 22) in
  let has_summer_time = Rng.below rng 3 <> 0 in
  { offset; has_summer_time }

(* --- Rules *)

type nth = First of int | Last
type monthly = Day of int | Weekday of { weekday : int; nth : nth }

type pattern =
  | Daily of { interval : int }
  | Weekly of { interval : int; weekdays : int  (** bit 0 is Monday *) }
  | Monthly of { interval : int; day : monthly }

type limit = Until of int | Count of int

type rule = {
  pattern : pattern;
  first_day : int;
  limit : limit;
  excluded : Days.t;
  from : int;  (** local minutes from midnight *)
  until : int;  (** above 1440 if the daypart ends the next day *)
}

let draw_pattern rng =
  match Rng.below rng 4 with
  | 0 -> Daily { interval = 1 + Rng.below rng 3 }
  | 1 ->
      let interval = 1 + Rng.below rng 3 in
      let weekdays = 1 + Rng.below rng 127 in
      Weekly { interval; weekdays }
  | 2 ->
      let interval = 1 + Rng.below rng 2 in
      let day = Day (1 + Rng.below rng 31) in
      Monthly { interval; day }
  | _ ->
      let interval = 1 + Rng.below rng 2 in
      let weekday = Rng.below rng 7 in
      let nth = match Rng.below rng 5 with 0 -> Last | n -> First n in
      Monthly { interval; day = Weekday { weekday; nth } }

let draw_rule rng new_year =
  let pattern = draw_pattern rng in
  let first_day = new_year + Rng.below rng 120 in
  let limit =
    if Rng.below rng 2 = 0 then Until (first_day + Rng.below rng 365) else Count (1 + Rng.below rng 200)
  in
  let excluded_count = Rng.below rng 12 in
  let excluded = Days.of_list (List.init excluded_count (fun _ -> first_day + Rng.below rng 200)) in
  let from = 15 * Rng.below rng 96 in
  let until = from + (15 * (1 + Rng.below rng 40)) in
  { pattern; first_day; limit; excluded; from; until }

let rec steps first last interval = if first > last then [] else first :: steps (first + interval) last interval

let day_in month = function
  | Day day ->
      let found = first_of_month month + day - 1 in
      if found < first_of_month (month + 1) then Some found else None
  | Weekday { weekday; nth = Last } -> Some (last_weekday_of_month month weekday)
  | Weekday { weekday; nth = First nth } ->
      let first = first_of_month month in
      Some (first + ((weekday - weekday_of first + 7) mod 7) + (7 * (nth - 1)))

(** The days from [first] to [last] on which the pattern falls, in order. *)
let matching_days pattern first last =
  let in_range = List.filter (fun day -> first <= day && day <= last) in
  match pattern with
  | Daily { interval } -> steps first last interval
  | Weekly { interval; weekdays } ->
      let chosen = List.filter (fun weekday -> (weekdays lsr weekday) land 1 = 1) (List.init 7 Fun.id) in
      steps (first - weekday_of first) last (7 * interval)
      |> List.concat_map (fun monday -> List.map (Int.add monday) chosen)
      |> in_range
  | Monthly { interval; day } ->
      steps (month_of first) (month_of last) interval |> List.filter_map (fun month -> day_in month day) |> in_range

let occurrences { pattern; first_day; limit; excluded; _ } last_day =
  let days =
    match limit with
    | Until day -> matching_days pattern first_day (Int.min day last_day)
    | Count count -> List.take count (matching_days pattern first_day last_day)
  in
  List.filter (fun day -> not (Days.mem day excluded)) days

(* --- The timer wheel *)

(** Holds timers by id, from 0. Minutes are counted from the wheel's start. *)
module Wheel = struct
  let level_bits = 6
  let level_size = 1 lsl level_bits
  let levels = 4
  let unscheduled = -1

  (** Linked in a ring with the others of its bucket and the bucket's head. *)
  type timer = { id : int; mutable due : int; mutable bucket : int; mutable previous : timer; mutable next : timer }

  type t = {
    mutable now : int;
    timers : timer array;
    heads : timer array;  (** one for each bucket, level by level *)
  }

  let make_timer id =
    let rec timer = { id; due = 0; bucket = unscheduled; previous = timer; next = timer } in
    timer

  let create count =
    {
      now = 0;
      timers = Array.init count make_timer;
      heads = Array.init (levels * level_size) (fun _ -> make_timer unscheduled);
    }

  let rec level_for wait = if wait < level_size then 0 else 1 + level_for (wait lsr level_bits)
  let bucket_at level minute = (level * level_size) + ((minute lsr (level * level_bits)) mod level_size)

  let link wheel timer =
    let bucket = bucket_at (level_for (timer.due - wheel.now)) timer.due in
    let head = wheel.heads.(bucket) in
    timer.bucket <- bucket;
    timer.previous <- head;
    timer.next <- head.next;
    head.next.previous <- timer;
    head.next <- timer

  let unlink timer =
    timer.bucket <- unscheduled;
    timer.previous.next <- timer.next;
    timer.next.previous <- timer.previous

  (** The timer must not be scheduled yet. One that is overdue fires in the next minute. *)
  let schedule wheel id due =
    let timer = wheel.timers.(id) in
    timer.due <- Int.max due (wheel.now + 1);
    link wheel timer

  (** The timer must be scheduled. *)
  let unschedule wheel id = unlink wheel.timers.(id)

  let timers_in wheel bucket =
    let head = wheel.heads.(bucket) in
    let rec go timer timers = if timer == head then timers else go timer.next (timer :: timers) in
    go head.next []

  (** Spreads the current bucket of a level over the levels below. *)
  let cascade wheel level =
    List.iter
      (fun timer ->
        unlink timer;
        link wheel timer)
      (timers_in wheel (bucket_at level wheel.now))

  (** Moves on by a minute and returns the timers that are due, in order. Call [take] before firing each. *)
  let tick wheel =
    wheel.now <- wheel.now + 1;
    let rec cascade_from level =
      if level < levels && wheel.now mod (1 lsl (level * level_bits)) = 0 then (
        cascade wheel level;
        cascade_from (level + 1))
    in
    cascade_from 1;
    List.sort Int.compare (List.map (fun timer -> timer.id) (timers_in wheel (bucket_at 0 wheel.now)))

  (** Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it. *)
  let take wheel id =
    let timer = wheel.timers.(id) in
    let is_due = timer.bucket = bucket_at 0 wheel.now in
    if is_due then unlink timer;
    is_due
end

(* --- Plays *)

type state = Waiting | Live | Ended | Cancelled
type play = { rule : int; mutable state : state; mutable starts : int; mutable ends : int }

let rules = 300
let zones_per_rule = 8
let days_before = 2
let wheel_days = 370

(** Every occurrence of random rules, in minutes from [days_before] days before the year. *)
let plan_plays rng year =
  let new_year = first_of_month (month_index year 1) in
  let last_day = first_of_month (month_index (year + 1) 1) - 1 in
  let epoch = (new_year - days_before) * minutes_per_day in
  let plays = Dynarray.create () in
  for rule = 0 to rules - 1 do
    let ({ from; until; _ } as drawn) = draw_rule rng new_year in
    let days = occurrences drawn last_day in
    for _ = 1 to zones_per_rule do
      let zone = draw_zone rng in
      let add day =
        let minute_of local = to_utc zone ((day * minutes_per_day) + local) - epoch in
        Dynarray.add_last plays { rule; state = Waiting; starts = minute_of from; ends = minute_of until }
      in
      List.iter add days
    done
  done;
  Dynarray.to_array plays

(** Starts and ends plays as the wheel's timers fire; a play's timer has the play's index as id. *)
type playout = {
  plays : play array;
  wheel : Wheel.t;
  live : int array;  (** by rule *)
  mutable cancelled : int;
  mutable postponed : int;
}

let make_playout plays =
  let wheel = Wheel.create (Array.length plays) in
  Array.iteri (fun id play -> Wheel.schedule wheel id play.starts) plays;
  { plays; wheel; live = Array.make rules 0; cancelled = 0; postponed = 0 }

let add_live playout play difference = playout.live.(play.rule) <- playout.live.(play.rule) + difference

(** Starts or ends the play; true if it started. *)
let fire playout id =
  let play = playout.plays.(id) in
  match play.state with
  | Live ->
      play.state <- Ended;
      add_live playout play (-1);
      false
  | Waiting | Ended | Cancelled ->
      play.state <- Live;
      add_live playout play 1;
      Wheel.schedule playout.wheel id play.ends;
      true

let cancel playout id =
  let play = playout.plays.(id) in
  let cancel_scheduled () =
    play.state <- Cancelled;
    Wheel.unschedule playout.wheel id;
    playout.cancelled <- playout.cancelled + 1
  in
  match play.state with
  | Ended | Cancelled -> ()
  | Waiting -> cancel_scheduled ()
  | Live ->
      add_live playout play (-1);
      cancel_scheduled ()

let postpone playout id minutes =
  let play = playout.plays.(id) in
  match play.state with
  | Live | Ended | Cancelled -> ()
  | Waiting ->
      play.starts <- play.starts + minutes;
      play.ends <- play.ends + minutes;
      Wheel.unschedule playout.wheel id;
      Wheel.schedule playout.wheel id play.starts;
      playout.postponed <- playout.postponed + 1

(** After a start, sometimes changes a random play. *)
let disturb rng playout =
  let count = Array.length playout.plays in
  match Rng.below rng 16 with
  | 0 -> cancel playout (Rng.below rng count)
  | 1 ->
      let id = Rng.below rng count in
      postpone playout id (1 + Rng.below rng 4320)
  | _ -> ()

let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let year = 2026 + Rng.below rng 4 in
      let playout = make_playout (plan_plays rng year) in
      let { plays; wheel; live; _ } = playout in
      let fire_timer id =
        if Wheel.take wheel id then (
          let started = fire playout id in
          List.iter (Hash.add hash) [ wheel.now; id; live.(plays.(id).rule) ];
          if started then disturb rng playout)
      in
      for _ = 1 to wheel_days * minutes_per_day do
        List.iter fire_timer (Wheel.tick wheel)
      done;
      List.iter (Hash.add hash) [ Array.length plays; playout.cancelled; playout.postponed ];
      Hash.value hash)
