open Rule

type error_kind =
  | Unexpected_character
  | Unterminated_string
  | Number_too_large
  | Unexpected_token
  | Unknown_field
  | Unknown_category
  | Type_mismatch

exception Error of { kind : error_kind; at : int }

let max_number = 1_000_000_000

type token = Word of string | Symbol of string | Text of string | Number of int | End

let text_field_of = function "country" -> Some Country | "city" -> Some City | "venue" -> Some Venue | _ -> None

let number_field_of = function
  | "floor" -> Some Floor
  | "impressions" -> Some Impressions
  | "open" -> Some Open
  | "close" -> Some Close
  | "width" -> Some Width
  | "height" -> Some Height
  | _ -> None

let comparison_of = function
  | "<" -> Some Less
  | "<=" -> Some At_most
  | ">" -> Some Greater
  | ">=" -> Some At_least
  | "==" -> Some Equal
  | "!=" -> Some Not_equal
  | _ -> None

(** Every token with its position, and [End] at the end. *)
let lex text =
  let length = String.length text in
  let rec run_from at test = if at < length && test text.[at] then run_from (at + 1) test else at in
  let slice from until = String.sub text from (until - from) in
  let rec go start tokens =
    let fail kind = raise (Error { kind; at = start }) in
    let continue_at next token = go next ((token, start) :: tokens) in
    if start = length then Array.of_list (List.rev ((End, start) :: tokens))
    else
      match text.[start] with
      | ' ' -> go (start + 1) tokens
      | 'a' .. 'z' ->
          let next = run_from start Char.Ascii.is_lower in
          continue_at next (Word (slice start next))
      | '0' .. '9' -> (
          let next = run_from start Char.Ascii.is_digit in
          match int_of_string_opt (slice start next) with
          | Some value when value <= max_number -> continue_at next (Number value)
          | _ -> fail Number_too_large)
      | '"' -> (
          match String.index_from_opt text (start + 1) '"' with
          | Some closing -> continue_at (closing + 1) (Text (slice (start + 1) closing))
          | None -> fail Unterminated_string)
      | '<' | '>' | '=' | '!' ->
          let next = if start + 1 < length && text.[start + 1] = '=' then start + 2 else start + 1 in
          let symbol = slice start next in
          if Option.is_none (comparison_of symbol) then fail Unexpected_character;
          continue_at next (Symbol symbol)
      | '(' | ')' | ',' | '+' | '-' | '*' -> continue_at (start + 1) (Symbol (slice start (start + 1)))
      | _ -> fail Unexpected_character
  in
  go 0 []

type t = { tokens : (token * int) array; mutable position : int }

let peek parser = fst parser.tokens.(parser.position)
let advance parser = parser.position <- parser.position + 1

(** Fails at the next token. *)
let fail parser kind = raise (Error { kind; at = snd parser.tokens.(parser.position) })

(** Moves past the word or symbol if it is next. *)
let accept parser text =
  match peek parser with
  | (Word next | Symbol next) when String.equal next text ->
      advance parser;
      true
  | _ -> false

let expect parser text = if not (accept parser text) then fail parser Unexpected_token

let parse_number parser =
  let sign = if accept parser "-" then -1 else 1 in
  match peek parser with
  | Number value ->
      advance parser;
      sign * value
  | Text _ -> fail parser Type_mismatch
  | Word _ | Symbol _ | End -> fail parser Unexpected_token

let parse_string parser =
  match peek parser with
  | Text text ->
      advance parser;
      text
  | Number _ -> fail parser Type_mismatch
  | Word _ | Symbol _ | End -> fail parser Unexpected_token

let parse_factor parser =
  match peek parser with
  | Word word -> (
      match number_field_of word with
      | Some field ->
          advance parser;
          Field field
      | None -> fail parser (if Option.is_some (text_field_of word) then Type_mismatch else Unknown_field))
  | Symbol _ | Text _ | Number _ | End -> Rule.Number (parse_number parser)

let parse_product parser =
  let rec go left = if accept parser "*" then go (Arithmetic (Times, left, parse_factor parser)) else left in
  go (parse_factor parser)

let parse_sum parser =
  let rec go left =
    if accept parser "+" then go (Arithmetic (Plus, left, parse_product parser))
    else if accept parser "-" then go (Arithmetic (Minus, left, parse_product parser))
    else left
  in
  go (parse_product parser)

let peek_comparison parser = match peek parser with Symbol symbol -> comparison_of symbol | _ -> None

let parse_comparison parser =
  match peek_comparison parser with
  | Some op ->
      advance parser;
      op
  | None -> fail parser Unexpected_token

let parse_text_test parser field =
  if accept parser "==" then Is (field, parse_string parser)
  else if accept parser "!=" then Not (Is (field, parse_string parser))
  else begin
    if Option.is_some (peek_comparison parser) then fail parser Type_mismatch;
    let negated = accept parser "not" in
    expect parser "in";
    expect parser "(";
    let rec parse_values values =
      let values = parse_string parser :: values in
      if accept parser "," then parse_values values else List.rev values
    in
    let rule = One_of (field, parse_values []) in
    expect parser ")";
    if negated then Not rule else rule
  end

let parse_between parser =
  expect parser "(";
  let value = parse_sum parser in
  expect parser ",";
  let low = parse_number parser in
  expect parser ",";
  let high = parse_number parser in
  expect parser ")";
  Between { value; low; high }

let parse_blocks parser =
  expect parser "(";
  let start = parser.position in
  let category = parse_number parser in
  if category < 0 || category >= Pool.category_count then begin
    parser.position <- start;
    fail parser Unknown_category
  end;
  expect parser ")";
  Blocks category

let parse_comparison_of_sums parser =
  let left = parse_sum parser in
  let op = parse_comparison parser in
  Compare (op, left, parse_sum parser)

let rec parse_any parser = parse_joined parser "or" parse_all (fun parts -> Any parts)
and parse_all parser = parse_joined parser "and" parse_unary (fun parts -> All parts)

(** Parts with a word between them; a part that stands alone is not joined. *)
and parse_joined parser word parse_part join =
  let rec go parts =
    let parts = parse_part parser :: parts in
    if accept parser word then go parts else match parts with [ part ] -> part | _ -> join (List.rev parts)
  in
  go []

and parse_unary parser = if accept parser "not" then Not (parse_unary parser) else parse_test parser

and parse_test parser =
  if accept parser "(" then begin
    let rule = parse_any parser in
    expect parser ")";
    rule
  end
  else if accept parser "true" then Constant true
  else if accept parser "false" then Constant false
  else if accept parser "between" then parse_between parser
  else if accept parser "blocks" then parse_blocks parser
  else if accept parser "tag" then begin
    expect parser "has";
    Has_tag (parse_string parser)
  end
  else
    match peek parser with
    | Word word -> (
        match text_field_of word with
        | Some field ->
            advance parser;
            parse_text_test parser field
        | None -> parse_comparison_of_sums parser)
    | Symbol _ | Text _ | Number _ | End -> parse_comparison_of_sums parser

let parse text =
  let parser = { tokens = lex text; position = 0 } in
  let rule = parse_any parser in
  match peek parser with End -> rule | Word _ | Symbol _ | Text _ | Number _ -> fail parser Unexpected_token
