(* Real and imaginary parts are separate arrays, and are transformed in place. *)

type t = { size : int; cosines : float array; sines : float array }

(** [size] must be a power of two. *)
let make size =
  let angle k = 2. *. Maths.pi *. Float.of_int k /. Float.of_int size in
  {
    size;
    cosines = Array.init (size / 2) (fun k -> Maths.cos (angle k));
    sines = Array.init (size / 2) (fun k -> Maths.sin (angle k));
  }

(** Moves every element to the index with its bits in reverse order. *)
let reverse_bits (values : float array) =
  let size = Array.length values in
  (* Adds 1 to a number with its bits in reverse order. *)
  let rec increase j bit = if j land bit <> 0 then increase (j lxor bit) (bit lsr 1) else j lor bit in
  let j = ref 0 in
  for i = 1 to size - 1 do
    j := increase !j (size lsr 1);
    if i < !j then (
      let value = values.(i) in
      values.(i) <- values.(!j);
      values.(!j) <- value)
  done

(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)
let transform fft re im sign =
  reverse_bits re;
  reverse_bits im;
  let half = ref 1 in
  while !half < fft.size do
    let stride = fft.size / (2 * !half) in
    for block = 0 to stride - 1 do
      let start = 2 * !half * block in
      for k = 0 to !half - 1 do
        let wr = fft.cosines.(k * stride) in
        let wi = sign *. fft.sines.(k * stride) in
        let a = start + k in
        let b = a + !half in
        let rr = wr *. re.(b) in
        let ii = wi *. im.(b) in
        let ri = wr *. im.(b) in
        let ir = wi *. re.(b) in
        let tr = rr -. ii in
        let ti = ri +. ir in
        re.(b) <- re.(a) -. tr;
        im.(b) <- im.(a) -. ti;
        re.(a) <- re.(a) +. tr;
        im.(a) <- im.(a) +. ti
      done
    done;
    half := 2 * !half
  done

let forward fft re im = transform fft re im (-1.)

let inverse fft re im =
  let scale values = Array.map_inplace (fun x -> x /. Float.of_int fft.size) values in
  transform fft re im 1.;
  scale re;
  scale im
