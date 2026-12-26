let source_size = 12_000_000
let window_size = 4_000_000

let draw_run rng =
  let shortest, lengths, first, count =
    match Rng.below rng 20 with
    | kind when kind < 12 -> (4, 12, 0x20, 95)
    | kind when kind < 16 -> (1, 4, 0x80, 0x780)
    | kind when kind < 19 -> (1, 6, 0x800, 0xf000)
    | _ -> (1, 3, 0x10000, 0x100000)
  in
  let length = shortest + Rng.below rng lengths in
  List.init length (fun _ ->
      let code_point = first + Rng.below rng count in
      let is_past_surrogates = code_point >= 0xd800 && code_point < 0x10000 in
      if is_past_surrogates then code_point + 0x800 else code_point)

let draw_damage rng =
  let ranges =
    match Rng.below rng 8 with
    | 0 -> [ (0x80, 64) ]
    | 1 -> [ (0xe1, 1); (0x80, 64) ]
    | 2 -> [ (0xf1, 1); (0x80, 64); (0x80, 64) ]
    | 3 -> [ (0xc0, 1); (0x80, 64) ]
    | 4 -> [ (0xe0, 1); (0x80, 32); (0x80, 64) ]
    | 5 -> [ (0xed, 1); (0xa0, 32); (0x80, 64) ]
    | 6 -> [ (0xf4, 1); (0x90, 48); (0x80, 64); (0x80, 64) ]
    | _ -> [ (0xf5, 11) ]
  in
  List.map (fun (first, count) -> if count = 1 then first else first + Rng.below rng count) ranges

let make_source rng =
  (* One run and its damage take less than 64 bytes. *)
  let out = Utf.create_output (source_size + 64) in
  while out.size < source_size do
    List.iter (Utf.add_utf8 out) (draw_run rng);
    if Rng.below rng 8 = 0 then List.iter (Utf.add_byte out) (draw_damage rng)
  done;
  out.bytes

let class_count = 11

let class_of code_point =
  if code_point = 0x20 then 0
  else if code_point >= 0x30 && code_point <= 0x39 then 1
  else if code_point >= 0x41 && code_point <= 0x5a then 2
  else if code_point >= 0x61 && code_point <= 0x7a then 3
  else if code_point < 0x80 then 4
  else if code_point < 0x100 then 5
  else if code_point < 0x800 then 6
  else if code_point = Utf.replacement then 7
  else if code_point >= 0xe000 && code_point <= 0xf8ff then 8
  else if code_point < 0x10000 then 9
  else 10

let count_classes ({ code_points; length; _ } : Utf.decoded) =
  let counts = Array.make class_count 0 in
  for n = 0 to length - 1 do
    let class_ = class_of code_points.(n) in
    counts.(class_) <- counts.(class_) + 1
  done;
  counts

let () =
  let source = make_source (Rng.create 1) in
  Bench.run (fun i ->
      let from = Rng.below (Rng.create i) (source_size - window_size + 1) in
      let decoded = Utf.decode_utf8 source ~from ~size:window_size in
      let counts = count_classes decoded in
      let utf16 = Utf.encode_utf16 decoded in
      let utf8 = Utf.utf16_to_utf8 utf16 in

      let hash = Hash.create () in
      Hash.add hash decoded.replacements;
      Array.iter (Hash.add hash) counts;
      Hash.add hash utf16.size;
      if i mod 8 = 7 then Hash.add_bytes hash (Bytes.sub utf8.bytes 0 utf8.size) else Hash.add hash utf8.size;
      Hash.value hash)
