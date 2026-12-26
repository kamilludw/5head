type tree = Empty | Node of { value : int; left : tree; right : tree }

let large_depth = 22

(** Depth and number of trees; about the same number of nodes for each depth. *)
let batches = [ (4, 16_000); (8, 1240); (12, 100); (16, 8) ]

let rec grow rng depth =
  let value = Rng.below rng 1_000_000 in
  let left = grow_child rng depth in
  let right = grow_child rng depth in
  Node { value; left; right }

and grow_child rng parent_depth = if parent_depth = 0 || Rng.below rng 16 = 0 then Empty else grow rng (parent_depth - 1)

let rec count = function Empty -> 0 | Node { left; right; _ } -> 1 + count left + count right

(** Depends on every value and on the shape. *)
let rec mix = function
  | Empty -> 1
  | Node { value; left; right } -> (value + (31 * mix left) + (17 * mix right)) land 0xffffffff

(** Up to [steps] steps down, each to a random side. *)
let rec descend rng steps tree =
  match tree with
  | Node { left; right; _ } when steps > 0 -> (
      match if Rng.below rng 2 = 0 then left else right with Empty -> tree | child -> descend rng (steps - 1) child)
  | _ -> tree

let () =
  let large = grow (Rng.create 1) large_depth in
  Bench.run (fun i ->
      let rng = Rng.create (i + 10) in
      let hash = Hash.create () in
      List.iter
        (fun (depth, trees) ->
          for _ = 1 to trees do
            let tree = grow rng depth in
            Hash.add hash (count tree);
            Hash.add hash (mix tree)
          done)
        batches;
      for _ = 1 to 20 do
        Hash.add hash (mix (descend rng 8 large))
      done;
      Hash.value hash)
