(** The old lines from [old_start] to before [old_end] give way to those new ones. *)
type change = { old_start : int; old_end : int; new_start : int; new_end : int }

(** How far each diagonal [k = x - y] got in the old version; diagonal 0 is in the middle. *)
type reach = { centre : int; furthest : int array }

let at reach k = reach.furthest.(reach.centre + k)

(** A copy of the diagonals from [-d] to [d]. *)
let window reach d = { centre = d; furthest = Array.sub reach.furthest (reach.centre - d) ((2 * d) + 1) }

(** Whether the best way to diagonal [k] in round [d] adds a line, coming from [k + 1]. *)
let comes_by_adding reach k d = k = -d || (k <> d && at reach (k - 1) < at reach (k + 1))

(** Myers' greedy algorithm: for each round but the last, how far the diagonals got. The latest comes first. *)
let find_rounds (old_lines : int array) (new_lines : int array) =
  let old_length = Array.length old_lines in
  let new_length = Array.length new_lines in
  let centre = old_length + new_length + 1 in
  let reach = { centre; furthest = Array.make ((2 * centre) + 1) 0 } in
  let rec follow_equal x k =
    if x < old_length && x - k < new_length && old_lines.(x) = new_lines.(x - k) then follow_equal (x + 1) k else x
  in
  (* Whether round [d] gets to the end of both, from diagonal [k] on. *)
  let rec reaches_end d k =
    k <= d
    &&
    let start = if comes_by_adding reach k d then at reach (k + 1) else at reach (k - 1) + 1 in
    let x = follow_equal start k in
    reach.furthest.(centre + k) <- x;
    (x >= old_length && x - k >= new_length) || reaches_end d (k + 2)
  in
  let rec search d rounds = if reaches_end d (-d) then rounds else search (d + 1) (window reach d :: rounds) in
  search 0 []

(** Follows the rounds back from the end of both versions. *)
let find_changes rounds old_length new_length =
  let step (changes, k) reach =
    (* The window of round d - 1. *)
    let d = reach.centre + 1 in
    let is_added = comes_by_adding reach k d in
    let k = if is_added then k + 1 else k - 1 in
    let old_start = at reach k in
    let new_start = old_start - k in
    let old_end = if is_added then old_start else old_start + 1 in
    let new_end = if is_added then new_start + 1 else new_start in
    let changes =
      match changes with
      | next :: later when next.old_start = old_end && next.new_start = new_end ->
          { next with old_start; new_start } :: later
      | _ -> { old_start; old_end; new_start; new_end } :: changes
    in
    (changes, k)
  in
  fst (List.fold_left step ([], old_length - new_length) rounds)
