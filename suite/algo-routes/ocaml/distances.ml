(* In whole metres between all pairs of stops. *)

type t = { size : int; metres : int array }

let make size measure = { size; metres = Array.init (size * size) (fun n -> measure (n / size) (n mod size)) }
let between distances a b = distances.metres.((a * distances.size) + b)
