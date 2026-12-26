(* A binary heap with the lowest entry on top. *)

type entry = { priority : int; node : int }
type t = entry Dynarray.t

let create () : t = Dynarray.create ()
let is_before a b = a.priority < b.priority || (a.priority = b.priority && a.node < b.node)

let push (heap : t) item =
  let rec rise i =
    let parent = (i - 1) / 2 in
    if i > 0 && is_before item (Dynarray.get heap parent) then (
      Dynarray.set heap i (Dynarray.get heap parent);
      rise parent)
    else Dynarray.set heap i item
  in
  Dynarray.add_last heap item;
  rise (Dynarray.length heap - 1)

(** Puts [item] in the place of the top and lets it sink. *)
let sift_down (heap : t) item =
  let length = Dynarray.length heap in
  let rec sink i =
    let left = (2 * i) + 1 in
    if left >= length then Dynarray.set heap i item
    else
      let right = left + 1 in
      let child = if right < length && is_before (Dynarray.get heap right) (Dynarray.get heap left) then right else left in
      let below = Dynarray.get heap child in
      if is_before below item then (
        Dynarray.set heap i below;
        sink child)
      else Dynarray.set heap i item
  in
  sink 0

let pop (heap : t) =
  match Dynarray.pop_last_opt heap with
  | Some last when not (Dynarray.is_empty heap) ->
      let top = Dynarray.get heap 0 in
      sift_down heap last;
      Some top
  | popped -> popped
