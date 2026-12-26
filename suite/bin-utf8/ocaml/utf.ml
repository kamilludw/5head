let replacement = 0xfffd

(** Bytes with room for the longest result there could be; the first [size] are in use. *)
type output = { bytes : bytes; mutable size : int }

let create_output capacity = { bytes = Bytes.create capacity; size = 0 }

let add_byte out byte =
  Bytes.set_uint8 out.bytes out.size byte;
  out.size <- out.size + 1

type decoded = { code_points : int array; length : int;  (** how many of them are in use *) replacements : int }

(** Decodes [size] bytes. Every maximal subpart of a bad sequence becomes one U+FFFD. *)
let decode_utf8 bytes ~from ~size =
  let until = from + size in
  let code_points = Array.make size 0 in
  let length = ref 0 in
  let replacements = ref 0 in
  let add code_point =
    code_points.(!length) <- code_point;
    incr length
  in
  let replace () =
    add replacement;
    incr replacements
  in
  (* [low] and [high] limit what the next byte may be. Returns where the next sequence starts. *)
  let rec continue at missing code_point low high =
    if missing = 0 then begin
      add code_point;
      at
    end
    else
      let byte = if at < until then Bytes.get_uint8 bytes at else 0 in
      if byte >= low && byte <= high then continue (at + 1) (missing - 1) ((code_point lsl 6) lor (byte land 0x3f)) 0x80 0xbf
      else begin
        replace ();
        at
      end
  in
  let rec go at =
    if at < until then
      let lead = Bytes.get_uint8 bytes at in
      let at = at + 1 in
      if lead < 0x80 then begin
        add lead;
        go at
      end
      else if lead >= 0xc2 && lead <= 0xdf then go (continue at 1 (lead land 0x1f) 0x80 0xbf)
      else if lead >= 0xe0 && lead <= 0xef then
        go (continue at 2 (lead land 0x0f) (if lead = 0xe0 then 0xa0 else 0x80) (if lead = 0xed then 0x9f else 0xbf))
      else if lead >= 0xf0 && lead <= 0xf4 then
        go (continue at 3 (lead land 0x07) (if lead = 0xf0 then 0x90 else 0x80) (if lead = 0xf4 then 0x8f else 0xbf))
      else begin
        replace ();
        go at
      end
  in
  go from;
  { code_points; length = !length; replacements = !replacements }

let add_utf8 out code_point =
  let add_continuation shift = add_byte out (0x80 lor (code_point lsr shift land 0x3f)) in
  if code_point < 0x80 then add_byte out code_point
  else if code_point < 0x800 then begin
    add_byte out (0xc0 lor (code_point lsr 6));
    add_continuation 0
  end
  else if code_point < 0x10000 then begin
    add_byte out (0xe0 lor (code_point lsr 12));
    add_continuation 6;
    add_continuation 0
  end
  else begin
    add_byte out (0xf0 lor (code_point lsr 18));
    add_continuation 12;
    add_continuation 6;
    add_continuation 0
  end

let add_unit out unit =
  add_byte out (unit land 0xff);
  add_byte out (unit lsr 8)

(** Little-endian. *)
let encode_utf16 { code_points; length; _ } =
  let out = create_output (4 * length) in
  for n = 0 to length - 1 do
    let code_point = code_points.(n) in
    if code_point < 0x10000 then add_unit out code_point
    else begin
      let offset = code_point - 0x10000 in
      add_unit out (0xd800 lor (offset lsr 10));
      add_unit out (0xdc00 lor (offset land 0x3ff))
    end
  done;
  out

(** For well-formed little-endian UTF-16. *)
let utf16_to_utf8 { bytes; size } =
  let out = create_output (size / 2 * 3) in
  let read_unit at = Bytes.get_uint8 bytes at lor (Bytes.get_uint8 bytes (at + 1) lsl 8) in
  let rec go at =
    if at < size then
      let unit = read_unit at in
      if unit >= 0xd800 && unit <= 0xdbff then begin
        add_utf8 out (0x10000 + ((unit land 0x3ff) lsl 10) + (read_unit (at + 2) land 0x3ff));
        go (at + 4)
      end
      else begin
        add_utf8 out unit;
        go (at + 2)
      end
  in
  go 0;
  out
