let expression_count = 6_000
let instants = 6
let fires = 5
let last_instant = 60_000_000
let search_years = 10
let minutes_per_day = 1440
let damages = "?x-/,*9 "

type field = { min : int; max : int; names : string array }

let fields =
  [|
    { min = 0; max = 59; names = [||] };
    { min = 0; max = 23; names = [||] };
    { min = 1; max = 31; names = [||] };
    { min = 1; max = 12; names = [| "JAN"; "FEB"; "MAR"; "APR"; "MAY"; "JUN"; "JUL"; "AUG"; "SEP"; "OCT"; "NOV"; "DEC" |] };
    { min = 0; max = 7; names = [| "SUN"; "MON"; "TUE"; "WED"; "THU"; "FRI"; "SAT" |] };
  |]

type date = { year : int; month : int; day : int }

(** The day number of a date. Years start in March here, which puts the leap day last. *)
let days_from_civil { year; month; day } =
  let year = if month > 2 then year else year - 1 in
  let months_since_march = (month + 9) mod 12 in
  let leap_days = (year / 4) - (year / 100) + (year / 400) in
  (365 * year) + leap_days + (((153 * months_since_march) + 2) / 5) + day - 1 - 719_468

(** The inverse of [days_from_civil], for days from 1970 on. *)
let civil_from_days day_number =
  let shifted = day_number + 719_468 in
  let era = shifted / 146_097 in
  let day_of_era = shifted mod 146_097 in
  let year_of_era = (day_of_era - (day_of_era / 1460) + (day_of_era / 36_524) - (day_of_era / 146_096)) / 365 in
  let day_of_year = day_of_era - ((365 * year_of_era) + (year_of_era / 4) - (year_of_era / 100)) in
  let months_since_march = ((5 * day_of_year) + 2) / 153 in
  let month = if months_since_march < 10 then months_since_march + 3 else months_since_march - 9 in
  let year = (era * 400) + year_of_era in
  {
    year = (if month <= 2 then year + 1 else year);
    month;
    day = day_of_year - (((153 * months_since_march) + 2) / 5) + 1;
  }

let days_in_month year = function
  | 2 -> if year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) then 29 else 28
  | 4 | 6 | 9 | 11 -> 30
  | _ -> 31

type error_kind = Field_count | Bad_value | Out_of_range | Reversed_range | Bad_step

(** The field is its index in [fields]. *)
exception Invalid of { kind : error_kind; field : int }

let number_of_kind = function Field_count -> 0 | Bad_value -> 1 | Out_of_range -> 2 | Reversed_range -> 3 | Bad_step -> 4

(** The values of each field, ascending. *)
type schedule = {
  minutes : int list;
  hours : int list;
  days : int list;
  months : int list;
  weekdays : int list;  (** 0 is Sunday *)
  either_day : bool;  (** whether a matching day of the month or a matching weekday is enough *)
}

let parse_number text = if String.for_all Char.Ascii.is_digit text then int_of_string_opt text else None

let parse_value text index =
  let { min; max; names } = fields.(index) in
  let value =
    match parse_number text with
    | Some number -> number
    | None -> (
        match Array.find_index (String.equal (String.uppercase_ascii text)) names with
        | Some position -> min + position
        | None -> raise (Invalid { kind = Bad_value; field = index }))
  in
  if value < min || value > max then raise (Invalid { kind = Out_of_range; field = index });
  value

type item = { from : int; upto : int; step : int }

let parse_step text index =
  match parse_number text with
  | Some step when step > 0 -> step
  | _ -> raise (Invalid { kind = Bad_step; field = index })

let split_step = String.split_first ~sep:"/"
let split_range = String.split_first ~sep:"-"

let parse_item text index =
  let range, step = match split_step text with Some (range, step) -> (range, Some step) | None -> (text, None) in
  let { min; max; _ } = fields.(index) in
  let from, upto =
    match split_range range with
    | _ when String.equal range "*" -> (min, max)
    | Some (first, last) ->
        let from = parse_value first index in
        (from, parse_value last index)
    | None ->
        let from = parse_value range index in
        (from, if Option.is_none step then from else max)
  in
  if from > upto then raise (Invalid { kind = Reversed_range; field = index });
  { from; upto; step = Option.fold step ~none:1 ~some:(fun step -> parse_step step index) }

let parse_field text index =
  let { max; _ } = fields.(index) in
  let allowed = Array.make (max + 1) false in
  let rec allow { from; upto; step } =
    if from <= upto then begin
      allowed.(from) <- true;
      allow { from = from + step; upto; step }
    end
  in
  List.iter (fun item -> allow (parse_item item index)) (String.split_on_char ',' text);
  List.filter (fun value -> allowed.(value)) (List.init (max + 1) Fun.id)

(** Sunday is both 0 and 7 in an expression, and 0 from here on. *)
let fold_sunday weekdays =
  match List.partition (fun weekday -> weekday = 7) weekdays with
  | [], _ -> weekdays
  | _, (0 :: _ as rest) -> rest
  | _, rest -> 0 :: rest

let parse expression =
  match String.split_on_char ' ' expression with
  | [ minutes_text; hours_text; days_text; months_text; weekdays_text ] ->
      let minutes = parse_field minutes_text 0 in
      let hours = parse_field hours_text 1 in
      let days = parse_field days_text 2 in
      let months = parse_field months_text 3 in
      let weekdays = fold_sunday (parse_field weekdays_text 4) in
      let is_restricted = Fun.negate (String.starts_with ~prefix:"*") in
      { minutes; hours; days; months; weekdays; either_day = is_restricted days_text && is_restricted weekdays_text }
  | _ -> raise (Invalid { kind = Field_count; field = 0 })

let contains (value : int) = List.exists (fun other -> other = value)

(** The first matching minute of the day. *)
let first_time schedule = (List.hd schedule.hours * 60) + List.hd schedule.minutes

(** The first matching minute of the day that is not before [from]. *)
let next_time schedule from =
  let hour = from / 60 in
  let this_hour =
    if contains hour schedule.hours then List.find_opt (fun minute -> minute >= from mod 60) schedule.minutes else None
  in
  match this_hour with
  | Some minute -> Some ((hour * 60) + minute)
  | None ->
      List.find_opt (fun later -> later > hour) schedule.hours
      |> Option.map (fun later -> (later * 60) + List.hd schedule.minutes)

(** The first matching day that is not before [from]. *)
let next_day schedule from =
  let { year; month; day } = civil_from_days from in
  let last_year = year + search_years in
  let rec search_months year month first_day =
    if year > last_year then None
    else if contains month schedule.months then
      let before_month = days_from_civil { year; month; day = 1 } - 1 in
      search_days year month before_month (days_in_month year month) first_day
    else search_next_month year month
  and search_days year month before_month last day =
    if day > last then search_next_month year month
    else
      let in_days = contains day schedule.days in
      (* 1970-01-01 was a Thursday. *)
      let in_weekdays = contains ((before_month + day + 4) mod 7) schedule.weekdays in
      if (in_days && in_weekdays) || (schedule.either_day && (in_days || in_weekdays)) then Some (before_month + day)
      else search_days year month before_month last (day + 1)
  and search_next_month year month = if month = 12 then search_months (year + 1) 1 1 else search_months year (month + 1) 1 in
  search_months year month day

let next_fire schedule after =
  let start = after + 1 in
  let today = start / minutes_per_day in
  let time = next_time schedule (start mod minutes_per_day) in
  let from = if Option.is_some time then today else today + 1 in
  next_day schedule from
  |> Option.map (fun day ->
         let minute_of_day = match time with Some time when day = today -> time | _ -> first_time schedule in
         (day * minutes_per_day) + minute_of_day)

let draw_field rng { min; max; names } =
  let kind = Rng.below rng 8 in
  let named = Rng.below rng 2 = 0 in
  let draw_value () = min + Rng.below rng (max - min + 1) in
  let write value = if named && value - min < Array.length names then names.(value - min) else Int.to_string value in
  let draw_step n = "/" ^ Int.to_string (2 + Rng.below rng n) in
  let draw_item _ =
    let shape = Rng.below rng 4 in
    let a = draw_value () in
    if shape < 2 then write a
    else
      let b = draw_value () in
      let range = write (Int.min a b) ^ "-" ^ write (Int.max a b) in
      if shape = 2 then range else range ^ draw_step 6
  in
  match kind with
  | 0 | 1 | 2 -> "*"
  | 3 -> "*" ^ draw_step 14
  | 4 ->
      let value = draw_value () in
      write value ^ draw_step 6
  | _ -> String.concat "," (List.init (1 + Rng.below rng 3) draw_item)

let draw_expression rng =
  let text = String.concat " " (Array.to_list (Array.map (draw_field rng) fields)) in
  let text = if Rng.below rng 4 = 0 then String.lowercase_ascii text else text in
  if Rng.below rng 12 > 0 then text
  else
    let at = Rng.below rng (String.length text) in
    let damage = damages.[Rng.below rng (String.length damages)] in
    String.mapi (fun k char -> if k = at then damage else char) text

(** Asks for the next fires after a minute until there is none. *)
let rec hash_fires hash schedule minute count =
  if count > 0 then
    match next_fire schedule minute with
    | None -> Hash.add hash 0
    | Some next ->
        Hash.add hash next;
        hash_fires hash schedule next (count - 1)

let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to expression_count do
        match parse (draw_expression rng) with
        | schedule ->
            for _ = 1 to instants do
              hash_fires hash schedule (Rng.below rng last_instant) fires
            done
        | exception Invalid { kind; field } ->
            Hash.add hash (number_of_kind kind);
            Hash.add hash field
      done;
      Hash.value hash)
