(* Looks for solutions until it has [limit] of them. *)

type t = { limit : int; mutable guesses : int; solutions : Bytes.t Dynarray.t }

let rec visit search board =
  if Board.propagate board then
    match Board.tightest_cell board with
    | None -> Dynarray.add_last search.solutions board.digits
    | Some cell -> guess search board cell (Board.candidates board cell)

(** Tries the digits in [mask] in ascending order. *)
and guess search board cell mask =
  if mask <> 0 && Dynarray.length search.solutions < search.limit then (
    let bit = mask land -mask in
    let next = Board.copy board in
    Board.place next cell bit;
    search.guesses <- search.guesses + 1;
    visit search next;
    guess search board cell (mask lxor bit))

let run digits ~limit =
  let search = { limit; guesses = 0; solutions = Dynarray.create () } in
  visit search (Board.of_digits digits);
  search

let solution_count search = Dynarray.length search.solutions
let first_solution search = Dynarray.get search.solutions 0
