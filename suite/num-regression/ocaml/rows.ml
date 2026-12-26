let training_count = 50_000
let count = 60_000
let tag_count = 32

(** Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen. *)
let field_sizes = [ 12; 16; 24; 7; 5; 24; 120; 500; 2000; 10_000 ]

let first_tag = 1 + List.fold_left ( + ) 0 field_sizes
let first_numeric = first_tag + tag_count
let feature_count = first_numeric + 2

type t = {
  starts : int array;  (** Row [r] has the entries from [starts.(r)] to before [starts.(r + 1)]. *)
  features : int array;
  values : float array;
  accepted : bool array;
}

let sigmoid x = 1. /. (1. +. Maths.exp (-.x))

(** The features of a row, each with its value. *)
let draw_entries rng =
  let draw_field first size =
    let u = Rng.float rng in
    (first + size, (first + Float.to_int (u *. u *. Float.of_int size), 1.))
  in
  let _, fields = List.fold_left_map draw_field 1 field_sizes in
  let start = Rng.below rng tag_count in
  let tags = List.init (Rng.below rng 5) (fun k -> (first_tag + ((start + (7 * k)) mod tag_count), 1.)) in
  let draw_numeric n =
    let twice = Rng.float rng *. 2. in
    (first_numeric + n, twice -. 1.)
  in
  let numeric = List.init 2 draw_numeric in
  ((0, 1.) :: fields) @ tags @ numeric

let make_hidden_weights () =
  let rng = Rng.create 1 in
  Array.init feature_count (fun _ ->
      let a = Rng.float rng in
      let b = Rng.float rng in
      let c = Rng.float rng in
      (a +. b +. c -. 1.5) *. 1.2)

let make () =
  let weights = make_hidden_weights () in
  let rng = Rng.create 2 in
  let add_entry score (feature, value) =
    let part = weights.(feature) *. value in
    score +. part
  in
  let draw_row _ =
    let entries = draw_entries rng in
    let score = List.fold_left add_entry 0. entries in
    (entries, Rng.float rng < sigmoid score)
  in
  let rows = List.init count draw_row in
  let entries = List.concat_map fst rows in
  let starts = Array.make (count + 1) 0 in
  List.iteri (fun row (entries, _) -> starts.(row + 1) <- starts.(row) + List.length entries) rows;
  {
    starts;
    features = Array.of_list (List.map fst entries);
    values = Array.of_list (List.map snd entries);
    accepted = Array.of_list (List.map snd rows);
  }
