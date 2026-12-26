(* The cells are row by row in one array. The functions that fill one work on the rows from [first] to before [stop], so
   that domains can share it. *)

let width = 1_280
let height = 1_024
let largest_plate = 80
let ambient = 20.

type t = float array

(** A rectangle that starts out hotter than the rest. *)
type plate = { left : int; top : int; columns : int; rows : int; temperature : float }

let draw_plate rng =
  let left = Rng.below rng (width - largest_plate) in
  let top = Rng.below rng (height - largest_plate) in
  let columns = 20 + Rng.below rng 60 in
  let rows = 20 + Rng.below rng 60 in
  let extra = 50. *. Rng.float rng in
  { left; top; columns; rows; temperature = 40. +. extra }

let make () : t = Array.make (width * height) 0.

let start (grid : t) plates first stop =
  Array.fill grid (first * width) ((stop - first) * width) ambient;
  List.iter
    (fun { left; top; columns; rows; temperature } ->
      for y = Int.max top first to Int.min (top + rows) stop - 1 do
        Array.fill grid ((y * width) + left) columns temperature
      done)
    plates

(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)
let step (current : t) (next : t) (conductivity : t) first stop =
  for y = first to stop - 1 do
    let row = y * width in
    if y = 0 || y = height - 1 then Array.blit current row next row width
    else
      let last = row + width - 1 in
      next.(row) <- current.(row);
      next.(last) <- current.(last);
      for cell = row + 1 to last - 1 do
        let heat = current.(cell) in
        let neighbours = current.(cell - width) +. current.(cell + width) +. current.(cell - 1) +. current.(cell + 1) in
        let given = 4. *. heat in
        let change = conductivity.(cell) *. (neighbours -. given) in
        next.(cell) <- heat +. change
      done
  done

let sum_rows (grid : t) (sums : float array) first stop =
  for y = first to stop - 1 do
    let sum = ref 0. in
    for cell = y * width to ((y + 1) * width) - 1 do
      sum := !sum +. grid.(cell)
    done;
    sums.(y) <- !sum
  done
