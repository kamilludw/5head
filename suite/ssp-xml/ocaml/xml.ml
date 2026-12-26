type fault = Unterminated | Mismatch | Entity | Syntax | Value

exception Error of { fault : fault; at : int }

(* Reading *)

type tag = { name : string; attributes : (string * string) list }
type token = Start of tag | End | Text of string | Eof

(** A pull parser. *)
type reader = {
  text : string;
  mutable position : int;
  mutable open_elements : string list;  (** the innermost first *)
  mutable self_closed : bool;  (** the last tag closed itself: its end is still to come *)
}

let make_reader text = { text; position = 0; open_elements = []; self_closed = false }
let fail reader fault = raise (Error { fault; at = reader.position })
let is_name_char char = Char.Ascii.is_alphanum char || match char with '-' | '.' | ':' | '_' -> true | _ -> false
let is_space = function ' ' | '\n' | '\t' | '\r' -> true | _ -> false

(** Moves past the characters that pass the test and returns where they started. *)
let pass_while reader test =
  let start = reader.position in
  let rec go at = if at < String.length reader.text && test reader.text.[at] then go (at + 1) else at in
  reader.position <- go start;
  start

(** What was read since [start]. *)
let read_since reader start = String.sub reader.text start (reader.position - start)

(** Moves past the mark if it is next. *)
let accept reader mark =
  let { text; position; _ } = reader in
  let length = String.length mark in
  let rec is_next k = k = length || (text.[position + k] = mark.[k] && is_next (k + 1)) in
  let accepted = position + length <= String.length text && is_next 0 in
  if accepted then reader.position <- position + length;
  accepted

type enclosure = { opening : string; closing : string; find_closing : ?start:int -> string -> int option }

let enclosure opening closing = { opening; closing; find_closing = String.find_first ~sub:closing }
let comment = enclosure "<!--" "-->"
let instruction = enclosure "<?" "?>"
let cdata = enclosure "<![CDATA[" "]]>"
let end_tag = enclosure "</" ">"
let double_quotes = enclosure "\"" "\""
let single_quotes = enclosure "'" "'"

(** If the opening mark is next, moves past the closing one after it and returns what is between them. *)
let read_enclosed reader { opening; closing; find_closing } =
  if not (accept reader opening) then None
  else
    let start = reader.position in
    match find_closing ~start reader.text with
    | None -> fail reader Unterminated
    | Some until ->
        reader.position <- until + String.length closing;
        Some (String.sub reader.text start (until - start))

(** What stands between [&] and [;]. *)
let character_of = function
  | "amp" -> Some '&'
  | "lt" -> Some '<'
  | "gt" -> Some '>'
  | "quot" -> Some '"'
  | "apos" -> Some '\''
  | _ -> None

let code_point_of entity =
  let number_from start radix is_digit =
    let digits = String.drop_first start entity in
    if String.for_all is_digit digits then int_of_string_opt (radix ^ digits) else None
  in
  let code =
    if String.starts_with ~prefix:"#x" entity then number_from 2 "0x" Char.Ascii.is_hex_digit
    else if String.starts_with ~prefix:"#" entity then number_from 1 "0u" Char.Ascii.is_digit
    else None
  in
  match code with Some code when code > 0 && Uchar.is_valid code -> Some (Uchar.of_int code) | _ -> None

let unescape reader raw =
  let text = Buffer.create (String.length raw) in
  let rec go from =
    match String.index_from_opt raw from '&' with
    | None -> Buffer.add_substring text raw from (String.length raw - from)
    | Some at -> (
        Buffer.add_substring text raw from (at - from);
        match String.index_from_opt raw at ';' with
        | None -> fail reader Entity
        | Some until ->
            let entity = String.sub raw (at + 1) (until - at - 1) in
            (match (character_of entity, code_point_of entity) with
            | Some char, _ -> Buffer.add_char text char
            | None, Some code_point -> Buffer.add_utf_8_uchar text code_point
            | None, None -> fail reader Entity);
            go (until + 1))
  in
  if String.contains raw '&' then begin
    go 0;
    Buffer.contents text
  end
  else raw

let read_name reader =
  let start = pass_while reader is_name_char in
  if start = reader.position then fail reader Syntax;
  read_since reader start

let read_attribute reader =
  let name = read_name reader in
  if not (accept reader "=") then fail reader Syntax;
  match read_enclosed reader double_quotes with
  | Some value -> (name, unescape reader value)
  | None -> (
      match read_enclosed reader single_quotes with
      | Some value -> (name, unescape reader value)
      | None -> fail reader Syntax)

let read_tag reader =
  reader.position <- reader.position + 1;
  let name = read_name reader in
  let rec read_attributes attributes =
    let (_ : int) = pass_while reader is_space in
    if accept reader ">" then List.rev attributes
    else if accept reader "/>" then begin
      reader.self_closed <- true;
      List.rev attributes
    end
    else read_attributes (read_attribute reader :: attributes)
  in
  let attributes = read_attributes [] in
  reader.open_elements <- name :: reader.open_elements;
  { name; attributes }

let read_end reader name =
  match reader.open_elements with
  | innermost :: outer when String.equal innermost (String.drop_last_while is_space name) ->
      reader.open_elements <- outer;
      End
  | _ -> fail reader Mismatch

let rec next reader =
  if reader.self_closed then begin
    reader.self_closed <- false;
    reader.open_elements <- List.tl reader.open_elements;
    End
  end
  else if reader.position = String.length reader.text then
    if List.is_empty reader.open_elements then Eof else fail reader Unterminated
  else if reader.text.[reader.position] <> '<' then begin
    let start = pass_while reader (fun char -> char <> '<') in
    Text (unescape reader (read_since reader start))
  end
  else if Option.is_some (read_enclosed reader comment) || Option.is_some (read_enclosed reader instruction) then next reader
  else
    match read_enclosed reader cdata with
    | Some text -> Text text
    | None -> (
        match read_enclosed reader end_tag with Some name -> read_end reader name | None -> Start (read_tag reader))

(** The next child of the open element, which the caller must read to its end; [None] at the end of the open one. *)
let rec next_child reader =
  match next reader with Start tag -> Some tag | Text _ -> next_child reader | End | Eof -> None

(** Passes over the rest of the open element. *)
let rec skip reader =
  if Option.is_some (next_child reader) then begin
    skip reader;
    skip reader
  end

(** The text of the open element, up to its end. *)
let read_text reader =
  let rec go parts =
    match next reader with
    | Start _ ->
        skip reader;
        go parts
    | Text part -> go (part :: parts)
    | End | Eof -> String.trim (String.concat "" (List.rev parts))
  in
  go []

let attribute reader tag name =
  match List.find_opt (fun (key, _) -> String.equal key name) tag.attributes with
  | Some (_, value) -> value
  | None -> fail reader Value

(* Writing *)

type style = {
  cdata : bool;  (** write URLs as CDATA *)
  references : bool;  (** write characters beyond ASCII as references *)
}

type writer = { style : style; out : Buffer.t; mutable open_tags : string list  (** the innermost first *) }

let make_writer style =
  let out = Buffer.create 4096 in
  Buffer.add_string out "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n";
  { style; out; open_tags = [] }

let contents writer = Buffer.contents writer.out
let add writer = List.iter (Buffer.add_string writer.out)

let escape_of code_point references =
  if Uchar.to_int code_point < 128 then
    match Uchar.to_char code_point with
    | '&' -> Some "&amp;"
    | '<' -> Some "&lt;"
    | '>' -> Some "&gt;"
    | '"' -> Some "&quot;"
    | '\'' -> Some "&apos;"
    | _ -> None
  else if not references then None
  else
    let code = Uchar.to_int code_point in
    Some (if code < 256 then Printf.sprintf "&#%d;" code else Printf.sprintf "&#x%X;" code)

(** Copies the runs between the characters it replaces. *)
let add_escaped { style; out; _ } text =
  let rec go copied at =
    if at = String.length text then Buffer.add_substring out text copied (at - copied)
    else
      let decoded = String.get_utf_8_uchar text at in
      let next = at + Uchar.utf_decode_length decoded in
      match escape_of (Uchar.utf_decode_uchar decoded) style.references with
      | None -> go copied next
      | Some replacement ->
          Buffer.add_substring out text copied (at - copied);
          Buffer.add_string out replacement;
          go next next
  in
  go 0 0

let indent writer = List.iter (fun _ -> Buffer.add_string writer.out "  ") writer.open_tags

let add_tag writer name attributes =
  indent writer;
  add writer [ "<"; name ];
  List.iter
    (fun (attribute, value) ->
      add writer [ " "; attribute; "=\"" ];
      add_escaped writer value;
      add writer [ "\"" ])
    attributes;
  add writer [ ">" ]

let add_end writer name = add writer [ "</"; name; ">\n" ]

(** Writes an element with what [write_content] writes in it. *)
let write_parent ?(attributes = []) writer name write_content =
  add_tag writer name attributes;
  add writer [ "\n" ];
  let outer = writer.open_tags in
  writer.open_tags <- name :: outer;
  write_content ();
  writer.open_tags <- outer;
  indent writer;
  add_end writer name

let write_element ?(attributes = []) writer name text =
  add_tag writer name attributes;
  add_escaped writer text;
  add_end writer name

let write_url ?(attributes = []) writer name url =
  if writer.style.cdata then begin
    add_tag writer name attributes;
    add writer [ "<![CDATA["; url; "]]>" ];
    add_end writer name
  end
  else write_element ~attributes writer name url

(** A line of markup as it stands. *)
let write_raw writer markup =
  indent writer;
  add writer [ markup; "\n" ]
