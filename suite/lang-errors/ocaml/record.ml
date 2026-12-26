(* Parses one line. What is wrong with a value is an [error]; one level up it gets the name of its field. *)

type field = Code | Size | Hours | Floor | Position | Venue

type error =
  | Missing
  | Malformed of string
  | Out_of_range of { value : int; min : int; max : int }
  | Unknown of string

type field_error = { field : field; cause : error }
type size = { width : int; height : int }

(** Minutes after midnight. *)
type hours = { opens : int; closes : int }

(** In 1/10,000 degree. *)
type position = { latitude : int; longitude : int }

(** [venue] is a place in [Pool.venues]. *)
type t = { id : int; size : size; hours : hours; floor_cents : int; position : position; venue : int }

let field_number = function Code -> 0 | Size -> 1 | Hours -> 2 | Floor -> 3 | Position -> 4 | Venue -> 5

let field_name = function
  | Code -> "code"
  | Size -> "size"
  | Hours -> "hours"
  | Floor -> "floor"
  | Position -> "position"
  | Venue -> "venue"

let format_error { field; cause } =
  let problem =
    match cause with
    | Missing -> "missing"
    | Malformed text -> Printf.sprintf "cannot read %S" text
    | Out_of_range { value; min; max } -> Printf.sprintf "%d is not between %d and %d" value min max
    | Unknown text -> Printf.sprintf "unknown name %S" text
  in
  Printf.sprintf "%s: %s" (field_name field) problem

let ( let* ) = Result.bind

let required = function None | Some "" -> Error Missing | Some text -> Ok text
let within ~min ~max value = if value < min || value > max then Error (Out_of_range { value; min; max }) else Ok value
let cut text sep = Option.to_result (String.split_first ~sep text) ~none:(Malformed text)

let parse_digits text =
  let rec go at value =
    if at = String.length text then Ok value
    else
      match text.[at] with
      | '0' .. '9' as c -> go (at + 1) ((value * 10) + Char.code c - Char.code '0')
      | _ -> Error (Malformed text)
  in
  if String.is_empty text || String.length text > 9 then Error (Malformed text) else go 0 0

(** The value in units of the last decimal: [one] is 10 to the power of [decimals]. *)
let parse_decimal text ~decimals ~one =
  let is_negative = String.starts_with ~prefix:"-" text in
  let* whole, fraction = cut (if is_negative then String.drop_first 1 text else text) "." in
  if String.length fraction <> decimals then Error (Malformed text)
  else
    let* whole = parse_digits whole in
    let* fraction = parse_digits fraction in
    let value = (whole * one) + fraction in
    Ok (if is_negative then -value else value)

let parse_code text =
  if not (String.starts_with ~prefix:"SCR-" text) then Error (Malformed text)
  else
    let* id = parse_digits (String.drop_first 4 text) in
    within ~min:1 ~max:999_999 id

let parse_dimension text =
  let* pixels = parse_digits text in
  within ~min:1 ~max:16_384 pixels

let parse_size text =
  let* width, height = cut text "x" in
  let* width = parse_dimension width in
  let* height = parse_dimension height in
  Ok { width; height }

let parse_part text max =
  let* value = parse_digits text in
  within ~min:0 ~max value

let parse_time text =
  let* hour, minute = cut text ":" in
  let* hour = parse_part hour 24 in
  let* minute = parse_part minute 59 in
  Ok ((hour * 60) + minute)

let parse_hours text =
  let* opens, closes = cut text "-" in
  let* opens = parse_time opens in
  let* closes = parse_time closes in
  let* closes = within ~min:(opens + 1) ~max:1440 closes in
  Ok { opens; closes }

let parse_money text =
  let* cents = parse_decimal text ~decimals:2 ~one:100 in
  within ~min:1 ~max:100_000 cents

let parse_degrees text limit =
  let* degrees = parse_decimal text ~decimals:4 ~one:10_000 in
  within ~min:(-limit * 10_000) ~max:(limit * 10_000) degrees

let parse_position text =
  let* latitude, longitude = cut text "," in
  let* latitude = parse_degrees latitude 90 in
  let* longitude = parse_degrees longitude 180 in
  Ok { latitude; longitude }

let parse_venue text = Option.to_result (Array.find_index (String.equal text) Pool.venues) ~none:(Unknown text)

let parse_field field fields parse =
  let value =
    let* text = required (List.nth_opt fields (field_number field)) in
    parse text
  in
  Result.map_error (fun cause -> { field; cause }) value

let parse line =
  let fields = String.split_on_char ';' line in
  let* id = parse_field Code fields parse_code in
  let* size = parse_field Size fields parse_size in
  let* hours = parse_field Hours fields parse_hours in
  let* floor_cents = parse_field Floor fields parse_money in
  let* position = parse_field Position fields parse_position in
  let* venue = parse_field Venue fields parse_venue in
  Ok { id; size; hours; floor_cents; position; venue }
