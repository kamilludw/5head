type t = { id : int; text : string; weight : int }

let syllables =
  [| "an"; "bel"; "cor"; "dra"; "el"; "fim"; "gor"; "hal"; "in"; "jas"; "kel"; "lor"; "mi"; "nor"; "ost"; "pra"; "quil";
     "ros"; "sta"; "tor"; "um"; "vel"; "wes"; "zan" |]

let draw rng id =
  let count = 3 + Rng.below rng 2 in
  let word = String.concat "" (List.init count (fun _ -> syllables.(Rng.below rng (Array.length syllables)))) in
  let text = if Rng.below rng 4 = 0 then word else Printf.sprintf "%s %d" word (1 + Rng.below rng 99) in
  let u = Rng.float rng in
  { id; text; weight = Float.to_int (u *. u *. u *. 1_000_000.) }

(** The best name comes first. *)
let compare a b = match Int.compare b.weight a.weight with 0 -> Int.compare a.id b.id | order -> order

let is_better a b = compare a b < 0
let better_of a b = if is_better a b then a else b
