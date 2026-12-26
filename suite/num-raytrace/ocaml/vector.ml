(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)

type t = { x : float; y : float; z : float }

let make x y z = { x; y; z }
let ( + ) a b = { x = a.x +. b.x; y = a.y +. b.y; z = a.z +. b.z }
let ( - ) a b = { x = a.x -. b.x; y = a.y -. b.y; z = a.z -. b.z }
let ( * ) v k = { x = v.x *. k; y = v.y *. k; z = v.z *. k }

let dot a b =
  let x = a.x *. b.x in
  let y = a.y *. b.y in
  let z = a.z *. b.z in
  x +. y +. z

let length v = Float.sqrt (dot v v)
let unit v = v * (1. /. length v)
