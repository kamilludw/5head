(* Plain series, so that every language returns the same bits. Good to about 1e-14. OCaml fuses [x *. y +. z] on arm64,
   but not a product that has a name. *)

let ln2 = 0.6931471805599453
let pi = 3.141592653589793

let sin x =
  let turns = 2. *. pi *. Float.floor ((x /. (2. *. pi)) +. 0.5) in
  let r = x -. turns in
  let r = if r > pi /. 2. then pi -. r else if r < -.pi /. 2. then -.pi -. r else r in
  let r2 = r *. r in
  let rec series n sum =
    if n < 2. then sum
    else
      let term = r2 /. (n *. (n +. 1.)) *. sum in
      series (n -. 2.) (1. -. term)
  in
  r *. series 20. 1.

let cos x = sin (x +. (pi /. 2.))

let exp x =
  let k = Float.floor ((x /. ln2) +. 0.5) in
  let whole = k *. ln2 in
  let r = x -. whole in
  let rec series n sum =
    if n < 1. then sum
    else
      let term = r /. n *. sum in
      series (n -. 1.) (1. +. term)
  in
  let rec scale k sum = if k > 0. then scale (k -. 1.) (sum *. 2.) else if k < 0. then scale (k +. 1.) (sum /. 2.) else sum in
  scale k (series 14. 1.)

(** For [x > 0]. *)
let ln x =
  let rec reduce m k = if m > 1.5 then reduce (m /. 2.) (k +. 1.) else if m < 0.75 then reduce (m *. 2.) (k -. 1.) else (m, k) in
  let m, k = reduce x 0. in
  let z = (m -. 1.) /. (m +. 1.) in
  let z2 = z *. z in
  let rec series n sum =
    if n < 1. then sum
    else
      let term = z2 *. sum in
      series (n -. 2.) ((1. /. n) +. term)
  in
  let fraction = 2. *. z *. series 25. 0. in
  let whole = k *. ln2 in
  fraction +. whole
