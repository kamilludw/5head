(* The protobuf wire format: varints, tags and everything nested. *)

type kind = Varint | Fixed64 | Nested | Fixed32

let max_varint_size = 8
let max_int53 = (1 lsl 53) - 1

module Writer = struct
  type t = { mutable bytes : bytes; mutable size : int }

  let create () = { bytes = Bytes.create 512; size = 0 }

  (** Makes room for [count] more bytes and returns where they go. *)
  let reserve w count =
    let at = w.size in
    let capacity = Bytes.length w.bytes in
    if at + count > capacity then w.bytes <- Bytes.extend w.bytes 0 (Int.max capacity count);
    w.size <- at + count;
    at

  let rec varint w n =
    let at = reserve w 1 in
    if n < 128 then Bytes.set_uint8 w.bytes at n
    else begin
      Bytes.set_uint8 w.bytes at (n land 127 lor 128);
      varint w (n lsr 7)
    end

  let tag w field kind =
    let number = match kind with Varint -> 0 | Fixed64 -> 1 | Nested -> 2 | Fixed32 -> 5 in
    varint w ((field lsl 3) lor number)

  let int w field n =
    if n <> 0 then begin
      tag w field Varint;
      varint w n
    end

  let signed w field n = int w field (if n < 0 then (-2 * n) - 1 else 2 * n)
  let bool w field value = int w field (Bool.to_int value)

  let double w field x =
    if not (Float.equal x 0.) then begin
      tag w field Fixed64;
      let at = reserve w 8 in
      Bytes.set_int64_le w.bytes at (Int64.bits_of_float x)
    end

  let fixed32 w field n =
    if n <> 0 then begin
      tag w field Fixed32;
      let at = reserve w 4 in
      Bytes.set_int32_le w.bytes at (Int32.of_int n)
    end

  (** Writes the length in front of what starts at [start]. One byte is free for it; if it needs more, the content moves. *)
  let close w start =
    let length = w.size - start in
    let rec extra_bytes rest = if rest < 128 then 0 else 1 + extra_bytes (rest lsr 7) in
    let extra = extra_bytes length in
    if extra > 0 then begin
      ignore (reserve w extra);
      Bytes.blit w.bytes start w.bytes (start + extra) length
    end;
    let end_ = w.size in
    w.size <- start - 1;
    varint w length;
    w.size <- end_

  (** Something nested, which [write] writes; also if that is nothing. *)
  let nested w field write value =
    tag w field Nested;
    let start = reserve w 1 + 1 in
    write w value;
    close w start

  let text_element w field text =
    let write w text = Bytes.blit_string text 0 w.bytes (reserve w (String.length text)) (String.length text) in
    nested w field write text

  let text w field text = if not (String.is_empty text) then text_element w field text

  let blob w field bytes =
    let write w bytes = Bytes.blit bytes 0 w.bytes (reserve w (Bytes.length bytes)) (Bytes.length bytes) in
    if Bytes.length bytes > 0 then nested w field write bytes

  let packed w field numbers = if not (List.is_empty numbers) then nested w field (fun w -> List.iter (varint w)) numbers
end

type fault = Truncated | Bad_varint | Bad_tag | Bad_text | Bad_double

exception Fault of fault

module Reader = struct
  type t = { bytes : bytes; mutable at : int; until : int }

  let create bytes size = { bytes; at = 0; until = size }

  (** Steps over [size] bytes and returns where they start. *)
  let take r size =
    let at = r.at in
    if size > r.until - at then raise (Fault Truncated);
    r.at <- at + size;
    at

  let varint r =
    let rec go n value =
      if n = max_varint_size then raise (Fault Bad_varint);
      let byte = Bytes.get_uint8 r.bytes (take r 1) in
      let value = value lor ((byte land 127) lsl (7 * n)) in
      if byte >= 128 then go (n + 1) value else if value > max_int53 then raise (Fault Bad_varint) else value
    in
    go 0 0

  let signed r =
    let n = varint r in
    n lsr 1 lxor -(n land 1)

  let bool r = varint r <> 0

  let double r =
    let x = Int64.float_of_bits (Bytes.get_int64_le r.bytes (take r 8)) in
    if Float.is_finite x then x else raise (Fault Bad_double)

  let nested r =
    let size = varint r in
    let at = take r size in
    { r with at; until = at + size }

  let blob r =
    let { bytes; at; until } = nested r in
    Bytes.sub bytes at (until - at)

  let text r =
    let { bytes; at; until } = nested r in
    let text = Bytes.sub_string bytes at (until - at) in
    if String.is_valid_utf_8 text then text else raise (Fault Bad_text)

  (** Puts the numbers of a packed list in front of [numbers], last one first. *)
  let packed r numbers =
    let list = nested r in
    let rec go numbers = if list.at < list.until then go (varint list :: numbers) else numbers in
    go numbers

  let skip r = function
    | Varint -> ignore (varint r)
    | Fixed64 -> ignore (take r 8)
    | Nested -> ignore (nested r)
    | Fixed32 -> ignore (take r 4)

  (** Calls [read] with the number and kind of every field; it has to read the value or skip it. *)
  let rec fields r read =
    if r.at < r.until then begin
      let tag = varint r in
      if tag < 8 then raise (Fault Bad_tag);
      let kind =
        match tag land 7 with 0 -> Varint | 1 -> Fixed64 | 2 -> Nested | 5 -> Fixed32 | _ -> raise (Fault Bad_tag)
      in
      read (tag lsr 3) kind;
      fields r read
    end
end
