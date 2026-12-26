let screens = 3000
let days = 42
let hours = days * 24
let week = 168
let events = 3000

(** Bit 0 is Monday. *)
let weekday_sets = [| 0b111_1111; 0b111_1111; 0b001_1111; 0b110_0000 |]

(** From an hour until another. *)
let dayparts = [| (6, 10); (10, 16); (16, 20); (20, 24); (6, 20); (0, 24) |]

type request = { screens : int array; days : int list; daypart : int * int; share : int }
type conflict = { screen : int; hour : int }
type availability = { lowest_free : int; free_impressions : int; free_screens : int }

type inventory = {
  pool : Pool.screen array;
  expected : int array;  (** impressions, one row of [week] per screen *)
  by_country : int array array;
}

let make_inventory () =
  let pool = Pool.make screens 5 in
  let in_country country = List.filter (fun screen -> String.equal pool.(screen).country country) (List.init screens Fun.id) in
  {
    pool;
    expected = Array.concat (List.map Pool.hourly_impressions (Array.to_list pool));
    by_country = Array.map (fun country -> Array.of_list (in_country country)) Pool.countries;
  }

let draw_request rng inventory =
  let candidates = inventory.by_country.(Rng.below rng 12) in
  let count = Int.min (20 + Rng.below rng 100) (Array.length candidates) in
  let first = Rng.below rng (Array.length candidates - count + 1) in
  let first_day = Rng.below rng days in
  let day_count = 1 + Rng.below rng (Int.min 28 (days - first_day)) in
  let weekdays = weekday_sets.(Rng.below rng 4) in
  let daypart = dayparts.(Rng.below rng 6) in
  let share = 5 * (1 + Rng.below rng 8) in
  let is_covered day = (weekdays lsr (day mod 7)) land 1 = 1 in
  {
    screens = Array.sub candidates first count;
    days = List.filter is_covered (List.init day_count (fun n -> first_day + n));
    daypart;
    share;
  }

(** The hours of the daypart in which the screen is open; may be empty. *)
let open_hours inventory screen (from, until) =
  let s = inventory.pool.(screen) in
  (Int.max from s.open_hour, Int.min until s.close_hour)

type calendar = {
  inventory : inventory;
  free : Bytes.t;  (** per cent, one row of [hours] per screen *)
}

let make_calendar inventory = { inventory; free = Bytes.make (screens * hours) '\100' }

let find_conflict { inventory; free } request =
  let on_screen screen =
    let from, until = open_hours inventory screen request.daypart in
    let on_day day =
      let midnight = (screen * hours) + (day * 24) in
      let rec search hour =
        if hour >= until then None
        else if Bytes.get_uint8 free (midnight + hour) < request.share then Some { screen; hour = (day * 24) + hour }
        else search (hour + 1)
      in
      search from
    in
    List.find_map on_day request.days
  in
  Array.find_map on_screen request.screens

(** Adds to the free share of every covered hour. *)
let change { inventory; free } request difference =
  Array.iter
    (fun screen ->
      let from, until = open_hours inventory screen request.daypart in
      List.iter
        (fun day ->
          let midnight = (screen * hours) + (day * 24) in
          for at = midnight + from to midnight + until - 1 do
            Bytes.set_uint8 free at (Bytes.get_uint8 free at + difference)
          done)
        request.days)
    request.screens

(** All or nothing: fails with what is in the way. *)
let hold calendar request =
  match find_conflict calendar request with
  | Some conflict -> Error conflict
  | None -> Ok (change calendar request (-request.share))

let release calendar request = change calendar request request.share

let query { inventory; free } request =
  let lowest_free = ref 100 in
  let weighted = ref 0 in
  let free_screens = ref 0 in
  Array.iter
    (fun screen ->
      let from, until = open_hours inventory screen request.daypart in
      let lowest = ref 100 in
      List.iter
        (fun day ->
          let midnight = (screen * hours) + (day * 24) in
          let weekday = (screen * week) + (day mod 7 * 24) in
          for hour = from to until - 1 do
            let share = Bytes.get_uint8 free (midnight + hour) in
            lowest := Int.min !lowest share;
            weighted := !weighted + (inventory.expected.(weekday + hour) * share)
          done)
        request.days;
      lowest_free := Int.min !lowest_free !lowest;
      if !lowest >= request.share then incr free_screens)
    request.screens;
  { lowest_free = !lowest_free; free_impressions = !weighted / 100; free_screens = !free_screens }

let sum_row { free; _ } screen =
  let sum = ref 0 in
  for at = screen * hours to ((screen + 1) * hours) - 1 do
    sum := !sum + Bytes.get_uint8 free at
  done;
  !sum

(** Takes one out; the last takes its place. *)
let swap_remove items at =
  let item = Dynarray.get items at in
  let last = Dynarray.pop_last items in
  if at < Dynarray.length items then Dynarray.set items at last;
  item

let () =
  let inventory = make_inventory () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      let calendar = make_calendar inventory in
      let holds = Dynarray.create () in
      for _ = 1 to events do
        match Rng.below rng 10 with
        | 0 | 1 | 2 | 3 | 4 -> (
            let request = draw_request rng inventory in
            match hold calendar request with
            | Ok () ->
                Dynarray.add_last holds request;
                Hash.add hash 0
            | Error { screen; hour } -> List.iter (Hash.add hash) [ 1; screen; hour ])
        | 5 | 6 ->
            if not (Dynarray.is_empty holds) then (
              let at = Rng.below rng (Dynarray.length holds) in
              release calendar (swap_remove holds at);
              Hash.add hash at)
        | _ ->
            let { lowest_free; free_impressions; free_screens } = query calendar (draw_request rng inventory) in
            List.iter (Hash.add hash) [ lowest_free; free_impressions; free_impressions lsr 32; free_screens ]
      done;
      Hash.add hash (Dynarray.length holds);
      for screen = 0 to screens - 1 do
        Hash.add hash (sum_row calendar screen)
      done;
      Hash.value hash)
