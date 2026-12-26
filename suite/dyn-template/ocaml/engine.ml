module Names = Hashtbl.Make (String)

type value = Text of string | Int of int | Bool of bool | List of value list | Object of value Names.t
type date_format = Day | Time | Iso
type filter = Upper | Money of string | Pad of int | Date of date_format

type node =
  | Raw of string
  | Output of { path : string list; filters : filter list }
  | Each of { path : string list; body : node list }
  | If of { path : string list; yes : node list; no : node list }

(* Parsing *)

exception Syntax_error of string

let fail format = Printf.ksprintf (fun message -> raise (Syntax_error message)) format

let parse_path text =
  let path = String.split_on_char '.' (String.trim text) in
  if List.exists String.is_empty path || String.starts_with ~prefix:"#" (List.hd path) then fail "bad path: %s" text;
  path

let parse_filter text =
  let text = String.trim text in
  match String.split_first ~sep:":" text with
  | None when String.equal text "upper" -> Upper
  | Some ("money", currency) -> Money currency
  | Some ("pad", digits) -> (
      match int_of_string_opt digits with Some width -> Pad width | None -> fail "bad filter: %s" text)
  | Some ("date", "day") -> Date Day
  | Some ("date", "time") -> Date Time
  | Some ("date", "iso") -> Date Iso
  | _ -> fail "bad filter: %s" text

let parse_output tag =
  match String.split_on_char '|' tag with
  | path :: filters ->
      let path = parse_path path in
      Output { path; filters = List.map parse_filter filters }
  | [] -> fail "empty tag"

type parser = { source : string; mutable position : int }

let find_opening = String.find_first ~sub:"{{"
let find_closing = String.find_first ~sub:"}}"

(** The text before the next match, and moves past the match; [None] if there is none. *)
let take_until parser (find : ?start:int -> string -> int option) =
  let start = parser.position in
  find ~start parser.source
  |> Option.map (fun at ->
         parser.position <- at + 2;
         String.sub parser.source start (at - start))

let after_prefix ~prefix tag =
  if String.starts_with ~prefix tag then Some (String.drop_first (String.length prefix) tag) else None

(** Reads up to an [else] or closing tag and returns that tag, or [""] at the end of the source. *)
let rec parse_block parser nodes =
  let with_text text = if String.is_empty text then nodes else Raw text :: nodes in
  match take_until parser find_opening with
  | None ->
      let rest = String.drop_first parser.position parser.source in
      parser.position <- String.length parser.source;
      (List.rev (with_text rest), "")
  | Some text -> (
      let nodes = with_text text in
      match Option.map String.trim (take_until parser find_closing) with
      | None -> fail "unclosed tag at %d" parser.position
      | Some tag when String.equal tag "else" || String.starts_with ~prefix:"/" tag -> (List.rev nodes, tag)
      | Some tag -> parse_block parser (parse_tag parser tag :: nodes))

and parse_tag parser tag =
  match (after_prefix ~prefix:"#each " tag, after_prefix ~prefix:"#if " tag) with
  | Some path, _ ->
      let path = parse_path path in
      Each { path; body = parse_block_until parser "/each" }
  | None, Some path -> (
      let path = parse_path path in
      match parse_block parser [] with
      | yes, "/if" -> If { path; yes; no = [] }
      | yes, "else" -> If { path; yes; no = parse_block_until parser "/if" }
      | _, tag -> fail "expected {{/if}}, found {{%s}}" tag)
  | None, None -> parse_output tag

and parse_block_until parser closing =
  let nodes, tag = parse_block parser [] in
  if not (String.equal tag closing) then fail "expected {{%s}}, found {{%s}}" closing tag;
  nodes

let parse source =
  let nodes, tag = parse_block { source; position = 0 } [] in
  if not (String.is_empty tag) then fail "unexpected {{%s}}" tag;
  nodes

(* Values *)

let member name = function Object members -> Names.find_opt members name | Text _ | Int _ | Bool _ | List _ -> None

let is_true = function
  | Text text -> not (String.is_empty text)
  | Int n -> n <> 0
  | Bool b -> b
  | List items -> not (List.is_empty items)
  | Object _ -> true

let text_of = function
  | Text text -> text
  | Int n -> Int.to_string n
  | Bool b -> Bool.to_string b
  | List _ | Object _ -> ""

(* Filters *)

(** The standard library knows ASCII only. This adds the letters of Latin-1, which are all that the feeds have. *)
let uppercase text =
  let upper = Buffer.create (String.length text) in
  let rec go at =
    if at < String.length text then begin
      let decoded = String.get_utf_8_uchar text at in
      let point = Uchar.to_int (Uchar.utf_decode_uchar decoded) in
      let is_lower = (point >= 0x61 && point <= 0x7a) || (point >= 0xe0 && point <= 0xfe && point <> 0xf7) in
      Buffer.add_utf_8_uchar upper (Uchar.of_int (if is_lower then point - 0x20 else point));
      go (at + Uchar.utf_decode_length decoded)
    end
  in
  go 0;
  Buffer.contents upper

let pad width text = String.make (Int.max 0 (width - String.length text)) '0' ^ text
let two_digits n = pad 2 (Int.to_string n)

let format_money cents currency =
  let symbol = match currency with "EUR" -> "€" | "GBP" -> "£" | _ -> currency ^ " " in
  let sign = if cents < 0 then "-" else "" in
  let cents = Int.abs cents in
  let rec in_thousands n groups =
    if n < 1000 then Int.to_string n :: groups else in_thousands (n / 1000) (pad 3 (Int.to_string (n mod 1000)) :: groups)
  in
  String.concat "" [ sign; symbol; String.concat "," (in_thousands (cents / 100) []); "."; two_digits (cents mod 100) ]

let weekdays = [| "Thu"; "Fri"; "Sat"; "Sun"; "Mon"; "Tue"; "Wed" |]
let months = [| "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct"; "Nov"; "Dec" |]

(** Days since 1970 to a Gregorian year, month and day, counting years from 1 March so that the leap day comes last. *)
let civil_date days =
  let z = days + 719_468 in
  let era = z / 146_097 in
  let day_of_era = z mod 146_097 in
  let leap_days = (day_of_era / 1460) - (day_of_era / 36_524) + (day_of_era / 146_096) in
  let year_of_era = (day_of_era - leap_days) / 365 in
  let day_of_year = day_of_era - ((365 * year_of_era) + (year_of_era / 4) - (year_of_era / 100)) in
  let m = ((5 * day_of_year) + 2) / 153 in
  let day = day_of_year - (((153 * m) + 2) / 5) + 1 in
  let year = (era * 400) + year_of_era in
  if m < 10 then (year, m + 3, day) else (year + 1, m - 9, day)

let format_date epoch_seconds format =
  let minutes = epoch_seconds / 60 in
  let days = minutes / 1440 in
  match format with
  | Time -> two_digits (minutes / 60 mod 24) ^ ":" ^ two_digits (minutes mod 60)
  | Iso ->
      let year, month, day = civil_date days in
      String.concat "-" [ Int.to_string year; two_digits month; two_digits day ]
  | Day ->
      let _, month, day = civil_date days in
      String.concat " " [ weekdays.(days mod 7); Int.to_string day; months.(month - 1) ]

let apply value filter =
  Text
    (match (filter, value) with
    | Upper, _ -> uppercase (text_of value)
    | Pad width, _ -> pad width (text_of value)
    | Money currency, Int cents -> format_money cents currency
    | Date format, Int at -> format_date at format
    | (Money _ | Date _), _ -> "")

(* Rendering *)

let entity_of = function
  | '&' -> Some "&amp;"
  | '<' -> Some "&lt;"
  | '>' -> Some "&gt;"
  | '"' -> Some "&quot;"
  | '\'' -> Some "&#39;"
  | _ -> None

(** Copies the runs between the characters it replaces. *)
let add_escaped html text =
  let copied = ref 0 in
  let copy_until at = Buffer.add_substring html text !copied (at - !copied) in
  String.iteri
    (fun i char ->
      match entity_of char with
      | None -> ()
      | Some entity ->
          copy_until i;
          Buffer.add_string html entity;
          copied := i + 1)
    text;
  copy_until (String.length text)

(** The scopes start with the innermost one. *)
let lookup scopes = function
  | [] -> None
  | first :: rest ->
      let value = match first with "this" -> List.nth_opt scopes 0 | _ -> List.find_map (member first) scopes in
      List.fold_left (fun value name -> Option.bind value (member name)) value rest

let rec render_node html scopes = function
  | Raw text -> Buffer.add_string html text
  | Output { path; filters } ->
      lookup scopes path
      |> Option.iter (fun value -> add_escaped html (text_of (List.fold_left apply value filters)))
  | Each { path; body } -> (
      match lookup scopes path with
      | Some (List items) -> List.iter (fun item -> render_all html (item :: scopes) body) items
      | _ -> ())
  | If { path; yes; no } ->
      render_all html scopes (if Option.fold (lookup scopes path) ~none:false ~some:is_true then yes else no)

and render_all html scopes = List.iter (render_node html scopes)

let render template scopes =
  let html = Buffer.create 1024 in
  render_all html scopes template;
  Buffer.contents html
