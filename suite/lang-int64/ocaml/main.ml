let buffer_bytes = 524_288
let blocks = 8000
let block_bytes = 256
let keys = 160_000
let buckets = 64
let ids = 500_000
let nodes = 4

(* [Int64] wraps at 2^64, so only shifting, dividing, comparing and printing care about the sign. *)
let ( +% ) = Int64.add
let ( *% ) = Int64.mul
let ( ^% ) = Int64.logxor
let ( >>> ) = Int64.shift_right_logical
let rotate_left x n = Int64.logor (Int64.shift_left x n) (x >>> 64 - n)

module Split_mix = struct
  type t = { mutable state : int64 }

  let next random =
    let z = random.state +% 0x9e3779b97f4a7c15L in
    random.state <- z;
    let z = (z ^% (z >>> 30)) *% 0xbf58476d1ce4e5b9L in
    let z = (z ^% (z >>> 27)) *% 0x94d049bb133111ebL in
    z ^% (z >>> 31)
end

module Xx_hash = struct
  let prime_1 = 0x9e3779b185ebca87L
  let prime_2 = 0xc2b2ae3d27d4eb4fL
  let prime_3 = 0x165667b19e3779f9L
  let prime_4 = 0x85ebca77c2b2ae63L
  let prime_5 = 0x27d4eb2f165667c5L
  let mix_lane lane word = rotate_left (lane +% (word *% prime_2)) 31 *% prime_1
  let merge_lane hash lane = ((hash ^% mix_lane 0L lane) *% prime_1) +% prime_4

  (** Of [stripes] times 32 bytes; at least one. *)
  let hash_stripes buffer start stripes seed =
    let a = ref (seed +% prime_1 +% prime_2) in
    let b = ref (seed +% prime_2) in
    let c = ref seed in
    let d = ref (Int64.sub seed prime_1) in
    for n = 0 to stripes - 1 do
      let at = start + (32 * n) in
      a := mix_lane !a (Bytes.get_int64_le buffer at);
      b := mix_lane !b (Bytes.get_int64_le buffer (at + 8));
      c := mix_lane !c (Bytes.get_int64_le buffer (at + 16));
      d := mix_lane !d (Bytes.get_int64_le buffer (at + 24))
    done;
    let joined = rotate_left !a 1 +% rotate_left !b 7 +% rotate_left !c 12 +% rotate_left !d 18 in
    merge_lane (merge_lane (merge_lane (merge_lane joined !a) !b) !c) !d

  let avalanche hash =
    let hash = (hash ^% (hash >>> 33)) *% prime_2 in
    let hash = (hash ^% (hash >>> 29)) *% prime_3 in
    hash ^% (hash >>> 32)

  let hash buffer start length seed =
    let stripes = length / 32 in
    let first = if stripes = 0 then seed +% prime_5 else hash_stripes buffer start stripes seed in
    let hash = ref (first +% Int64.of_int length) in
    let at = ref (start + (32 * stripes)) in
    let stop = start + length in
    while !at + 8 <= stop do
      let mixed = !hash ^% mix_lane 0L (Bytes.get_int64_le buffer !at) in
      hash := (rotate_left mixed 27 *% prime_1) +% prime_4;
      at := !at + 8
    done;
    if !at + 4 <= stop then (
      let word = Int64.logand (Int64.of_int32 (Bytes.get_int32_le buffer !at)) 0xffffffffL in
      hash := (rotate_left (!hash ^% (word *% prime_1)) 23 *% prime_2) +% prime_3;
      at := !at + 4);
    for i = !at to stop - 1 do
      let byte = Int64.of_int (Bytes.get_uint8 buffer i) in
      hash := rotate_left (!hash ^% (byte *% prime_5)) 11 *% prime_1
    done;
    avalanche !hash
end

let fnv_prime = 0x100000001b3L

let fnv1a buffer start length =
  let hash = ref 0xcbf29ce484222325L in
  for i = start to start + length - 1 do
    hash := (!hash ^% Int64.of_int (Bytes.get_uint8 buffer i)) *% fnv_prime
  done;
  !hash

(** Ids that grow with time, and never repeat for a node even if the clock goes back. *)
module Id_maker = struct
  type t = { node : int; mutable time : int; mutable sequence : int }

  let time_shift = 22
  let node_shift = 12
  let node_mask = 1023
  let sequence_mask = 4095
  let create node = { node; time = 0; sequence = 0 }

  let next maker clock =
    if clock > maker.time then (
      maker.time <- clock;
      maker.sequence <- 0)
    else if maker.sequence < sequence_mask then maker.sequence <- maker.sequence + 1
    else (
      maker.time <- maker.time + 1;
      maker.sequence <- 0);
    let low = (maker.node lsl node_shift) lor maker.sequence in
    Int64.logor (Int64.shift_left (Int64.of_int maker.time) time_shift) (Int64.of_int low)

  let node_of id = (Int64.to_int id lsr node_shift) land node_mask
  let sequence_of id = Int64.to_int id land sequence_mask
end

let clock_start = 1_700_000_000_000
let clock_steps = [| -2; 1; 2; 3 |]

let add64 hash x =
  Hash.add hash (Int64.to_int (x >>> 32));
  Hash.add hash (Int64.to_int x)

(** Where a random number points to in the buffer. *)
let start_of word = Int64.to_int (word >>> 32) mod (buffer_bytes - block_bytes)

let hash_blocks hash random buffer =
  let digest = ref 0L in
  for _ = 1 to blocks do
    let word = Split_mix.next random in
    let length = Int64.to_int (Int64.unsigned_rem word 256L) in
    digest := Xx_hash.hash buffer (start_of word) length !digest;
    add64 hash !digest
  done

let count_keys hash random buffer =
  let counts = Array.make buckets 0 in
  let sum = ref 0L in
  for _ = 1 to keys do
    let word = Split_mix.next random in
    let length = 8 + Int64.to_int (Int64.unsigned_rem word 24L) in
    let key = fnv1a buffer (start_of word) length in
    let bucket = Int64.to_int (key >>> 58) in
    counts.(bucket) <- counts.(bucket) + 1;
    sum := !sum +% key
  done;
  Array.iter (Hash.add hash) counts;
  add64 hash !sum

let make_ids hash random =
  let makers = Array.init nodes Id_maker.create in
  let clock = ref clock_start in
  let made =
    Array.init ids (fun _ ->
        let word = Split_mix.next random in
        if Int64.equal (word >>> 51) 0L then clock := !clock + clock_steps.(Int64.to_int (word >>> 2) land 3);
        Id_maker.next makers.(Int64.to_int word land 3) !clock)
  in
  Array.fast_sort Int64.unsigned_compare made;
  let milliseconds = Array.make nodes 0 in
  let highest = Array.make nodes 0 in
  let fold = ref 0L in
  for i = 0 to ids - 1 do
    let id = made.(i) in
    fold := (!fold ^% id) *% fnv_prime;
    let node = Id_maker.node_of id in
    let sequence = Id_maker.sequence_of id in
    if sequence = 0 then milliseconds.(node) <- milliseconds.(node) + 1;
    highest.(node) <- Int.max highest.(node) sequence
  done;
  add64 hash !fold;
  for node = 0 to nodes - 1 do
    Hash.add hash milliseconds.(node);
    Hash.add hash highest.(node)
  done

let () =
  Bench.run (fun i ->
      let random = { Split_mix.state = Int64.of_int i } in
      let buffer = Bytes.create buffer_bytes in
      for word = 0 to (buffer_bytes / 8) - 1 do
        Bytes.set_int64_le buffer (8 * word) (Split_mix.next random)
      done;
      let hash = Hash.create () in
      hash_blocks hash random buffer;
      count_keys hash random buffer;
      make_ids hash random;
      Hash.value hash)
