(* FNV-1a over 32-bit words. An [int] has 63 bits, so it holds the unsigned state. *)

type t = { mutable state : int }

let create () = { state = 0x811c9dc5 }
let value hash = hash.state

(** The low 32 bits. *)
let add hash n = hash.state <- (hash.state lxor (n land 0xffffffff)) * 0x01000193 land 0xffffffff

(** The exact bits. *)
let add_float hash x =
  let bits = Int64.bits_of_float x in
  add hash (Int64.to_int (Int64.shift_right_logical bits 32));
  add hash (Int64.to_int bits)

(** Every code point, then their number. *)
let add_string hash s =
  let rec go i length =
    if i = String.length s then length
    else
      let point = String.get_utf_8_uchar s i in
      add hash (Uchar.to_int (Uchar.utf_decode_uchar point));
      go (i + Uchar.utf_decode_length point) (length + 1)
  in
  add hash (go 0 0)

(** Every byte, then their number. *)
let add_bytes hash bytes =
  Bytes.iter (fun c -> add hash (Char.code c)) bytes;
  add hash (Bytes.length bytes)
