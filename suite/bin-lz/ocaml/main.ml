let log_size = 5_242_880
let text_size = 4_194_304
let block_size = 262_144
let table_bits = 14
let min_match = 4
let max_offset = 65_535

(* The format wants the end of a block free of matches. *)
let last_match_start = 12
let last_literals = 5

(* --- Compressing *)

let rec add_length out length =
  if length < 255 then Buffer.add_uint8 out length
  else begin
    Buffer.add_uint8 out 255;
    add_length out (length - 255)
  end

(** The bytes from [from] up to [until], behind a token that also has the low four bits of a match. *)
let add_literals out input ~from ~until ~match_nibble =
  let count = until - from in
  Buffer.add_uint8 out ((Int.min count 15 lsl 4) lor match_nibble);
  if count >= 15 then add_length out (count - 15);
  Buffer.add_subbytes out input from count

let add_sequence out input ~from ~until ~offset ~match_length =
  let extra = match_length - min_match in
  add_literals out input ~from ~until ~match_nibble:(Int.min extra 15);
  Buffer.add_uint16_le out offset;
  if extra >= 15 then add_length out (extra - 15)

let read_word input at = Int32.to_int (Bytes.get_int32_le input at) land 0xffffffff

let compress input =
  let size = Bytes.length input in
  let table = Array.make (1 lsl table_bits) (-1) in
  let out = Buffer.create (size + (size / 255) + 16) in
  let rec match_end at offset =
    if at + last_literals < size && Bytes.get input at = Bytes.get input (at - offset) then match_end (at + 1) offset else at
  in
  (* [from] is where the literals start that are not written yet. *)
  let rec go from at =
    if at + last_match_start > size then add_literals out input ~from ~until:size ~match_nibble:0
    else
      let word = read_word input at in
      let slot = (word * 2654435761 land 0xffffffff) lsr (32 - table_bits) in
      let candidate = table.(slot) in
      table.(slot) <- at;
      if candidate >= 0 && at - candidate <= max_offset && read_word input candidate = word then begin
        let offset = at - candidate in
        let next = match_end (at + min_match) offset in
        add_sequence out input ~from ~until:at ~offset ~match_length:(next - at);
        go next next
      end
      else go from (at + 1)
  in
  go 0 0;
  Buffer.to_bytes out

(* --- Decompressing *)

type reader = { packed : bytes; mutable pos : int }

let read_byte reader =
  let byte = Bytes.get_uint8 reader.packed reader.pos in
  reader.pos <- reader.pos + 1;
  byte

(** A length that starts with four bits of the token. *)
let read_length reader nibble =
  let rec go length =
    let byte = read_byte reader in
    if byte = 255 then go (length + byte) else length + byte
  in
  if nibble < 15 then nibble else go nibble

let decompress packed original_size =
  let reader = { packed; pos = 0 } in
  let out = Bytes.create original_size in
  let rec go size =
    let token = read_byte reader in
    let literals = read_length reader (token lsr 4) in
    Bytes.blit packed reader.pos out size literals;
    reader.pos <- reader.pos + literals;
    if reader.pos < Bytes.length packed then begin
      let from = size + literals in
      let low = read_byte reader in
      let offset = low lor (read_byte reader lsl 8) in
      let until = from + min_match + read_length reader (token land 15) in
      (* Byte by byte, since a match may overlap what it writes. *)
      for at = from to until - 1 do
        Bytes.set out at (Bytes.get out (at - offset))
      done;
      go until
    end
  in
  go 0;
  out

(* --- The log *)

let format_time ms =
  let seconds = ms / 1000 in
  let minutes = seconds / 60 in
  let hours = minutes / 60 in
  let day = 5 + (hours / 24) in
  Printf.sprintf "2026-10-%02dT%02d:%02d:%02d.%03dZ" day (hours mod 24) (minutes mod 60) (seconds mod 60) (ms mod 1000)

let draw_event rng =
  let kind = Rng.below rng 10 in
  let screen = Printf.sprintf "SCR-%06d" (1 + Rng.below rng 3000) in
  match kind with
  | 0 | 1 | 2 | 3 | 4 | 5 ->
      let campaign = 1 + Rng.below rng 80 in
      let seconds = Rng.below rng 8 in
      let shown = 7800 + (seconds * 1000) + Rng.below rng 400 in
      let load = 20 + Rng.below rng 300 in
      Printf.sprintf "INFO player %s played cmp-%03d for %d ms, loaded in %d ms" screen campaign shown load
  | 6 ->
      let campaign = 1 + Rng.below rng 80 in
      Printf.sprintf "WARN player %s skipped cmp-%03d: creative is not in the cache" screen campaign
  | 7 ->
      let lost = Rng.below rng 90_000 in
      let attempt = 1 + Rng.below rng 5 in
      Printf.sprintf "ERROR network %s lost its connection for %d ms, retry %d" screen lost attempt
  | _ ->
      let files = 1 + Rng.below rng 40 in
      let size = Rng.next rng in
      let etag = Rng.next rng in
      Printf.sprintf "INFO sync %s fetched %d files, %d bytes, etag %08x" screen files size etag

let make_log () =
  let rng = Rng.create 1 in
  let text = Buffer.create (log_size + 256) in
  let rec go time =
    if Buffer.length text < log_size then begin
      let time = time + Rng.below rng 400 in
      let event = draw_event rng in
      Printf.bprintf text "%s %s\n" (format_time time) event;
      go time
    end
  in
  go 0;
  Bytes.sub (Buffer.to_bytes text) 0 log_size

let () =
  let log = make_log () in
  Bench.run (fun i ->
      let start = Rng.below (Rng.create i) (log_size - text_size + 1) in
      let hash = Hash.create () in
      for n = 0 to (text_size / block_size) - 1 do
        let block = Bytes.sub log (start + (n * block_size)) block_size in
        let packed = compress block in
        if not (Bytes.equal (decompress packed block_size) block) then failwith (Printf.sprintf "block %d did not survive" n);
        if i mod 8 = 7 then Hash.add_bytes hash packed else Hash.add hash (Bytes.length packed)
      done;
      Hash.value hash)
