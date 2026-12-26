(* A binary heap with the best candidate on top. *)

(** A name, or something that stands for several names of which this is the best. *)
type 'a candidate = { best : Name.t; group : 'a option }

type 'a t = 'a candidate Dynarray.t

let create () : 'a t = Dynarray.create ()

let push (heap : 'a t) item =
  let rec rise i =
    let parent = (i - 1) / 2 in
    if i > 0 && Name.is_better item.best (Dynarray.get heap parent).best then (
      Dynarray.set heap i (Dynarray.get heap parent);
      rise parent)
    else Dynarray.set heap i item
  in
  Dynarray.add_last heap item;
  rise (Dynarray.length heap - 1)

(** Puts [item] in the place of the top and lets it sink. *)
let sift_down (heap : 'a t) item =
  let length = Dynarray.length heap in
  let is_better a b = Name.is_better (Dynarray.get heap a).best (Dynarray.get heap b).best in
  let rec sink i =
    let left = (2 * i) + 1 in
    if left >= length then Dynarray.set heap i item
    else
      let child = if left + 1 < length && is_better (left + 1) left then left + 1 else left in
      let below = Dynarray.get heap child in
      if Name.is_better below.best item.best then (
        Dynarray.set heap i below;
        sink child)
      else Dynarray.set heap i item
  in
  sink 0

let pop (heap : 'a t) =
  match Dynarray.pop_last_opt heap with
  | Some last when not (Dynarray.is_empty heap) ->
      let top = Dynarray.get heap 0 in
      sift_down heap last;
      Some top
  | popped -> popped
