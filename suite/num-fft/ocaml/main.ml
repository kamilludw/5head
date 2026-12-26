let signal_length = 65_536
let signals = 3
let matrix_size = 256
let block_size = 64

let low_pass fft re cutoff =
  let length = Array.length re in
  let im = Array.make length 0. in
  Fft.forward fft re im;
  let removed = length - (2 * cutoff) - 1 in
  Array.fill re (cutoff + 1) removed 0.;
  Array.fill im (cutoff + 1) removed 0.;
  Fft.inverse fft re im

(** Adds the product of two blocks, which start at these rows and columns, to [c]. *)
let multiply_block (a : float array) (b : float array) (c : float array) n first_i first_k first_j =
  for i = first_i to first_i + block_size - 1 do
    for k = first_k to first_k + block_size - 1 do
      let factor = a.((i * n) + k) in
      for j = first_j to first_j + block_size - 1 do
        let product = factor *. b.((k * n) + j) in
        c.((i * n) + j) <- c.((i * n) + j) +. product
      done
    done
  done

(** The product of two [n] x [n] matrices, stored row by row. *)
let multiply a b n =
  let c = Array.make (n * n) 0. in
  let last_block = (n / block_size) - 1 in
  for i = 0 to last_block do
    for k = 0 to last_block do
      for j = 0 to last_block do
        multiply_block a b c n (i * block_size) (k * block_size) (j * block_size)
      done
    done
  done;
  c

let draw_noise rng length = Array.init length (fun _ -> Rng.float rng -. 0.5)

let () =
  let fft = Fft.make signal_length in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to signals do
        let signal = draw_noise rng signal_length in
        low_pass fft signal (1 + Rng.below rng ((signal_length / 2) - 1));
        Array.iter (Hash.add_float hash) signal
      done;
      let a = draw_noise rng (matrix_size * matrix_size) in
      let b = draw_noise rng (matrix_size * matrix_size) in
      Array.iter (Hash.add_float hash) (multiply a b matrix_size);
      Hash.value hash)
