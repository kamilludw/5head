(* Tokens: the user id and its HMAC. *)

(** Accepts [0-9]{1,9}. *)
let parse_digits text =
  let is_digit = function '0' .. '9' -> true | _ -> false in
  if String.length text > 0 && String.length text <= 9 && String.for_all is_digit text then Some (int_of_string text) else None

(** Accepts [1-9][0-9]{0,8}. *)
let parse_id text = if String.starts_with ~prefix:"0" text then None else parse_digits text

let sign ~secret user_id =
  let id = string_of_int user_id in
  id ^ "." ^ Digestif.SHA256.(to_hex (hmac_string ~key:secret id))

(** The user id in a valid Authorization header. 0 is the admin. *)
let verify ~secret header =
  match (String.split_first ~sep:"Bearer " header, String.split_first ~sep:"." header) with
  | Some ("", token), Some (before, _) -> (
      let id = String.drop_first (String.length "Bearer ") before in
      match if String.equal id "0" then Some 0 else parse_id id with
      | Some user_id when Eqaf.equal token (sign ~secret user_id) -> Some user_id
      | _ -> None)
  | _ -> None
