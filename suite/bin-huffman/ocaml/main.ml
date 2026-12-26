let source_size = 524_288
let blocks = 48
let symbols = 256
let max_bits = 12
let header_size = symbols / 2

(* --- The tree *)

type node = { weight : int; order : int; kind : kind }
and kind = Leaf of int | Inner of node * node

let is_before a b = a.weight < b.weight || (a.weight = b.weight && a.order < b.order)

(** A binary heap with the least node on top. *)
module Heap = struct
  let swap heap a b =
    let node = Dynarray.get heap a in
    Dynarray.set heap a (Dynarray.get heap b);
    Dynarray.set heap b node

  let rec sift_up heap at =
    let parent = (at - 1) / 2 in
    if at > 0 && is_before (Dynarray.get heap at) (Dynarray.get heap parent) then begin
      swap heap at parent;
      sift_up heap parent
    end

  let rec sift_down heap at =
    let left = (2 * at) + 1 in
    let right = left + 1 in
    if left < Dynarray.length heap then begin
      let is_right = right < Dynarray.length heap && is_before (Dynarray.get heap right) (Dynarray.get heap left) in
      let child = if is_right then right else left in
      if is_before (Dynarray.get heap child) (Dynarray.get heap at) then begin
        swap heap at child;
        sift_down heap child
      end
    end

  let push heap node =
    Dynarray.add_last heap node;
    sift_up heap (Dynarray.length heap - 1)

  let pop heap =
    if Dynarray.is_empty heap then None
    else begin
      swap heap 0 (Dynarray.length heap - 1);
      let least = Dynarray.pop_last heap in
      sift_down heap 0;
      Some least
    end
end

(** [None] if nothing was counted. *)
let build_tree counts =
  let heap = Dynarray.create () in
  Array.iteri (fun symbol weight -> if weight > 0 then Heap.push heap { weight; order = symbol; kind = Leaf symbol }) counts;
  let rec join order =
    match Heap.pop heap with
    | None -> None
    | Some left -> (
        match Heap.pop heap with
        | None -> Some left
        | Some right ->
            Heap.push heap { weight = left.weight + right.weight; order; kind = Inner (left, right) };
            join (order + 1))
  in
  join symbols

let rec set_depths lengths depth node =
  match node.kind with
  | Leaf symbol -> lengths.(symbol) <- Int.max depth 1
  | Inner (left, right) ->
      set_depths lengths (depth + 1) left;
      set_depths lengths (depth + 1) right

let rec find_lengths counts =
  let lengths = Array.make symbols 0 in
  Option.iter (set_depths lengths 0) (build_tree counts);
  if Array.for_all (fun length -> length <= max_bits) lengths then lengths
  else find_lengths (Array.map (fun count -> (count + 1) / 2) counts)

let canonical_codes lengths =
  let codes = Array.make symbols 0 in
  let next = ref 0 in
  for length = 1 to max_bits do
    next := !next lsl 1;
    for symbol = 0 to symbols - 1 do
      if lengths.(symbol) = length then begin
        codes.(symbol) <- !next;
        incr next
      end
    done
  done;
  codes

(* --- The bits *)

let encode input =
  let counts = Array.make symbols 0 in
  Bytes.iter (fun c -> counts.(Char.code c) <- counts.(Char.code c) + 1) input;
  let lengths = find_lengths counts in
  let codes = canonical_codes lengths in

  let total_bits = Array.fold_left ( + ) 0 (Array.map2 ( * ) counts lengths) in
  let output = Bytes.create (header_size + ((total_bits + 7) / 8)) in
  for pair = 0 to header_size - 1 do
    Bytes.set_uint8 output pair ((lengths.(2 * pair) lsl 4) lor lengths.((2 * pair) + 1))
  done;

  let at = ref header_size in
  let buffer = ref 0 in
  let pending = ref 0 in
  for n = 0 to Bytes.length input - 1 do
    let symbol = Bytes.get_uint8 input n in
    let length = lengths.(symbol) in
    buffer := (!buffer lsl length) lor codes.(symbol);
    pending := !pending + length;
    while !pending >= 8 do
      pending := !pending - 8;
      Bytes.set_uint8 output !at (!buffer lsr !pending land 0xff);
      incr at
    done
  done;
  if !pending > 0 then Bytes.set_uint8 output !at (!buffer lsl (8 - !pending) land 0xff);
  output

(** For every 12 bits the symbol they start with, and in the low four bits the length of its code. *)
let make_table lengths =
  let table = Array.make (1 lsl max_bits) 0 in
  Array.iteri
    (fun symbol code ->
      let length = lengths.(symbol) in
      let free = max_bits - length in
      if length > 0 then Array.fill table (code lsl free) (1 lsl free) ((symbol lsl 4) lor length))
    (canonical_codes lengths);
  table

let decode packed original_size =
  let read_length symbol =
    let pair = Bytes.get_uint8 packed (symbol / 2) in
    if symbol land 1 = 0 then pair lsr 4 else pair land 15
  in
  let table = make_table (Array.init symbols read_length) in

  let output = Bytes.create original_size in
  let at = ref header_size in
  let buffer = ref 0 in
  let pending = ref 0 in
  for n = 0 to original_size - 1 do
    while !pending < max_bits do
      let byte = if !at < Bytes.length packed then Bytes.get_uint8 packed !at else 0 in
      buffer := (!buffer lsl 8) lor byte;
      pending := !pending + 8;
      incr at
    done;
    let entry = table.(!buffer lsr (!pending - max_bits) land ((1 lsl max_bits) - 1)) in
    Bytes.set_uint8 output n (entry lsr 4);
    pending := !pending - (entry land 15)
  done;
  output

(* --- The sources *)

let make_text rng =
  let text = Buffer.create (source_size + 64) in
  while Buffer.length text < source_size do
    let hour = Rng.below rng 24 in
    let minute = Rng.below rng 60 in
    let screen = Rng.below rng 3000 in
    let campaign = Rng.below rng 80 in
    let shown = 7800 + Rng.below rng 9000 in
    Printf.bprintf text "%02d:%02d SCR-%06d played cmp-%03d for %d ms\n" hour minute screen campaign shown
  done;
  Bytes.sub (Buffer.to_bytes text) 0 source_size

let rec leading_zeros word = if word >= 0x80000000 then 0 else 1 + leading_zeros ((word lsl 1) lor 1)

(** Each group of 16 values is half as common as the one before. *)
let draw_residual rng =
  let group = Int.min 15 (leading_zeros (Rng.next rng)) in
  Char.chr ((16 * group) + Rng.below rng 16)

let make_mask rng =
  let mask = Bytes.create source_size in
  let rec go at =
    if at < source_size then begin
      let length = 1 + Rng.below rng 50_000 in
      let value = Char.chr (255 * Rng.below rng 2) in
      Bytes.fill mask at (Int.min length (source_size - at)) value;
      go (at + length)
    end
  in
  go 0;
  mask

let make_sources () =
  let rng = Rng.create 1 in
  let text = make_text rng in
  let residuals = Bytes.init source_size (fun _ -> draw_residual rng) in
  let hex = Bytes.init source_size (fun _ -> "0123456789abcdef".[Rng.below rng 16]) in
  let mask = make_mask rng in
  [| text; residuals; hex; mask |]

let () =
  let sources = make_sources () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for n = 1 to blocks do
        let source = sources.(Rng.below rng (Array.length sources)) in
        let size = 32_768 + Rng.below rng 65_537 in
        let block = Bytes.sub source (Rng.below rng (source_size - size)) size in
        let packed = encode block in
        if not (Bytes.equal (decode packed size) block) then failwith (Printf.sprintf "block %d did not survive" n);
        Hash.add_bytes hash (Bytes.sub packed 0 header_size);
        if i mod 8 = 7 then Hash.add_bytes hash packed else Hash.add hash (Bytes.length packed)
      done;
      Hash.value hash)
