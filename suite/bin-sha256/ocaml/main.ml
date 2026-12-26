let data_size = 1_048_576
let digests = 2000
let length_limits = [| 64; 512; 4096; 16_384 |]
let block_size = 64
let digest_size = 32

let initial_state =
  [| 0x6a09e667; 0xbb67ae85; 0x3c6ef372; 0xa54ff53a; 0x510e527f; 0x9b05688c; 0x1f83d9ab; 0x5be0cd19 |]

let round_constants =
  Array.concat
    [
      [| 0x428a2f98; 0x71374491; 0xb5c0fbcf; 0xe9b5dba5; 0x3956c25b; 0x59f111f1; 0x923f82a4; 0xab1c5ed5 |];
      [| 0xd807aa98; 0x12835b01; 0x243185be; 0x550c7dc3; 0x72be5d74; 0x80deb1fe; 0x9bdc06a7; 0xc19bf174 |];
      [| 0xe49b69c1; 0xefbe4786; 0x0fc19dc6; 0x240ca1cc; 0x2de92c6f; 0x4a7484aa; 0x5cb0a9dc; 0x76f988da |];
      [| 0x983e5152; 0xa831c66d; 0xb00327c8; 0xbf597fc7; 0xc6e00bf3; 0xd5a79147; 0x06ca6351; 0x14292967 |];
      [| 0x27b70a85; 0x2e1b2138; 0x4d2c6dfc; 0x53380d13; 0x650a7354; 0x766a0abb; 0x81c2c92e; 0x92722c85 |];
      [| 0xa2bfe8a1; 0xa81a664b; 0xc24b8b70; 0xc76c51a3; 0xd192e819; 0xd6990624; 0xf40e3585; 0x106aa070 |];
      [| 0x19a4c116; 0x1e376c08; 0x2748774c; 0x34b0bcb5; 0x391c0cb3; 0x4ed8aa4a; 0x5b9cca4f; 0x682e6ff3 |];
      [| 0x748f82ee; 0x78a5636f; 0x84c87814; 0x8cc70208; 0x90befffa; 0xa4506ceb; 0xbef9a3f7; 0xc67178f2 |];
    ]

(* An [int] has 63 bits: words are cut back to 32 after additions and shifts to the left. *)

let mask = 0xffffffff
let rotate_right word n = (word lsr n) lor (word lsl (32 - n)) land mask

let read_word bytes at =
  (Bytes.get_uint8 bytes at lsl 24)
  lor (Bytes.get_uint8 bytes (at + 1) lsl 16)
  lor (Bytes.get_uint8 bytes (at + 2) lsl 8)
  lor Bytes.get_uint8 bytes (at + 3)

let write_word bytes at word =
  for n = 0 to 3 do
    Bytes.set_uint8 bytes (at + n) (word lsr (24 - (8 * n)) land 0xff)
  done

(** A part of a larger array that is not copied. *)
type slice = { bytes : bytes; from : int; length : int }

let whole bytes = { bytes; from = 0; length = Bytes.length bytes }

type hasher = {
  state : int array;
  schedule : int array;
  rest : bytes;  (** the bytes that did not fill a block yet *)
  mutable used : int;
  mutable total : int;  (** bytes so far *)
}

let create_hasher () =
  { state = Array.copy initial_state; schedule = Array.make 64 0; rest = Bytes.create block_size; used = 0; total = 0 }

let compress hasher bytes from =
  let w = hasher.schedule in
  for t = 0 to 15 do
    w.(t) <- read_word bytes (from + (4 * t))
  done;
  for t = 16 to 63 do
    let early = w.(t - 15) and late = w.(t - 2) in
    let s0 = rotate_right early 7 lxor rotate_right early 18 lxor (early lsr 3) in
    let s1 = rotate_right late 17 lxor rotate_right late 19 lxor (late lsr 10) in
    w.(t) <- (w.(t - 16) + s0 + w.(t - 7) + s1) land mask
  done;

  let state = hasher.state in
  let rec rounds t a b c d e f g h =
    if t = 64 then List.iteri (fun n word -> state.(n) <- (state.(n) + word) land mask) [ a; b; c; d; e; f; g; h ]
    else
      let s1 = rotate_right e 6 lxor rotate_right e 11 lxor rotate_right e 25 in
      let choice = e land f lxor (lnot e land g) in
      let t1 = h + s1 + choice + round_constants.(t) + w.(t) in
      let s0 = rotate_right a 2 lxor rotate_right a 13 lxor rotate_right a 22 in
      let majority = a land b lxor (a land c) lxor (b land c) in
      rounds (t + 1) ((t1 + s0 + majority) land mask) a b c ((d + t1) land mask) e f g
  in
  rounds 0 state.(0) state.(1) state.(2) state.(3) state.(4) state.(5) state.(6) state.(7)

(** Whole blocks are compressed where they lie. *)
let rec add_blocks hasher { bytes; from; length } =
  if length >= block_size then begin
    compress hasher bytes from;
    add_blocks hasher { bytes; from = from + block_size; length = length - block_size }
  end
  else begin
    Bytes.blit bytes from hasher.rest 0 length;
    hasher.used <- length
  end

let update hasher ({ bytes; from; length } as piece) =
  hasher.total <- hasher.total + length;
  if hasher.used = 0 then add_blocks hasher piece
  else begin
    let count = Int.min length (block_size - hasher.used) in
    Bytes.blit bytes from hasher.rest hasher.used count;
    hasher.used <- hasher.used + count;
    if hasher.used = block_size then begin
      compress hasher hasher.rest 0;
      add_blocks hasher { bytes; from = from + count; length = length - count }
    end
  end

(** Ends the message; the hasher is of no use afterwards. *)
let digest hasher =
  let { state; rest; used; _ } = hasher in
  let clear_from at = Bytes.fill rest at (block_size - at) '\000' in
  Bytes.set_uint8 rest used 0x80;
  clear_from (used + 1);
  if used + 1 > block_size - 8 then begin
    compress hasher rest 0;
    clear_from 0
  end;
  let bit_length = 8 * hasher.total in
  write_word rest (block_size - 8) (bit_length lsr 32);
  write_word rest (block_size - 4) (bit_length land mask);
  compress hasher rest 0;
  let digest = Bytes.create digest_size in
  Array.iteri (fun n word -> write_word digest (4 * n) word) state;
  digest

let hash_all pieces =
  let hasher = create_hasher () in
  List.iter (update hasher) pieces;
  digest hasher

let sha256 message = hash_all [ message ]

let hmac_sha256 ~key message =
  let key = if key.length > block_size then whole (sha256 key) else key in
  let key_block = Bytes.make block_size '\000' in
  Bytes.blit key.bytes key.from key_block 0 key.length;
  let masked_key n = whole (Bytes.map (fun c -> Char.chr (Char.code c lxor n)) key_block) in
  let inner = hash_all [ masked_key 0x36; message ] in
  hash_all [ masked_key 0x5c; whole inner ]

let draw_slice rng bytes length = { bytes; from = Rng.below rng (data_size - length); length }

let () =
  let setup = Rng.create 1 in
  let data = Bytes.init data_size (fun _ -> Char.chr (Rng.next setup lsr 24)) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to digests do
        let limit = length_limits.(Rng.below rng (Array.length length_limits)) in
        let length = Rng.below rng limit in
        let message = draw_slice rng data length in
        let is_signed = Rng.below rng 2 = 1 in
        let digest =
          if is_signed then
            let key_length = 1 + Rng.below rng 100 in
            hmac_sha256 ~key:(draw_slice rng data key_length) message
          else sha256 message
        in
        Hash.add_bytes hash digest
      done;
      Hash.value hash)
