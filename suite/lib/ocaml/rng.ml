(* xorshift32 *)

type t = { mutable state : int }

(* Spread small seeds, and avoid the one state xorshift never leaves. *)
let create seed = { state = Int.max ((seed + 1) * 0x9e3779b1 land 0xffffffff) 1 }

let next rng =
  let s = rng.state in
  let s = s lxor (s lsl 13) land 0xffffffff in
  let s = s lxor (s lsr 17) in
  let s = s lxor (s lsl 5) land 0xffffffff in
  rng.state <- s;
  s

(** An integer in [\[0, n)]. *)
let below rng n = next rng mod n

(** A double in [\[0, 1)]. *)
let float rng = Float.of_int (next rng) /. 4294967296.
