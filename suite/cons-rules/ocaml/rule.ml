(* The language: its syntax tree, how it is simplified, evaluated and written. *)

type text_field = Country | City | Venue
type number_field = Floor | Impressions | Open | Close | Width | Height
type comparison = Less | At_most | Greater | At_least | Equal | Not_equal
type operator = Plus | Minus | Times
type sum = Number of int | Field of number_field | Arithmetic of operator * sum * sum

type t =
  | Constant of bool
  | All of t list
  | Any of t list
  | Not of t
  | Compare of comparison * sum * sum
  | Between of { value : sum; low : int; high : int }
  | Is of text_field * string
  | One_of of text_field * string list
  | Has_tag of string
  | Blocks of int

let name_of_text_field = function Country -> "country" | City -> "city" | Venue -> "venue"

let name_of_number_field = function
  | Floor -> "floor"
  | Impressions -> "impressions"
  | Open -> "open"
  | Close -> "close"
  | Width -> "width"
  | Height -> "height"

let symbol_of_comparison = function
  | Less -> "<"
  | At_most -> "<="
  | Greater -> ">"
  | At_least -> ">="
  | Equal -> "=="
  | Not_equal -> "!="

let symbol_of_operator = function Plus -> "+" | Minus -> "-" | Times -> "*"

(* Evaluating *)

let read_text (screen : Pool.screen) = function Country -> screen.country | City -> screen.city | Venue -> screen.venue

let read_number (screen : Pool.screen) = function
  | Floor -> screen.floor_cents
  | Impressions -> screen.weekly_impressions
  | Open -> screen.open_hour
  | Close -> screen.close_hour
  | Width -> screen.width
  | Height -> screen.height

let holds op (a : int) (b : int) =
  match op with
  | Less -> a < b
  | At_most -> a <= b
  | Greater -> a > b
  | At_least -> a >= b
  | Equal -> a = b
  | Not_equal -> a <> b

let apply op a b = match op with Plus -> a + b | Minus -> a - b | Times -> a * b

let rec value_of screen = function
  | Number value -> value
  | Field field -> read_number screen field
  | Arithmetic (op, left, right) -> apply op (value_of screen left) (value_of screen right)

let is_between low high value = low <= value && value <= high

let rec matches (screen : Pool.screen) = function
  | Constant value -> value
  | All parts -> List.for_all (matches screen) parts
  | Any parts -> List.exists (matches screen) parts
  | Not part -> not (matches screen part)
  | Compare (op, left, right) -> holds op (value_of screen left) (value_of screen right)
  | Between { value; low; high } -> is_between low high (value_of screen value)
  | Is (field, value) -> String.equal (read_text screen field) value
  | One_of (field, values) -> List.exists (String.equal (read_text screen field)) values
  | Has_tag tag -> List.exists (String.equal tag) screen.tags
  | Blocks category -> (screen.blocked_categories lsr category) land 1 = 1

(* Simplifying *)

let negated = function
  | Less -> At_least
  | At_most -> Greater
  | Greater -> At_most
  | At_least -> Less
  | Equal -> Not_equal
  | Not_equal -> Equal

let mirrored = function
  | Less -> Greater
  | At_most -> At_least
  | Greater -> Less
  | At_least -> At_most
  | (Equal | Not_equal) as op -> op

let rec simplify_sum = function
  | (Number _ | Field _) as sum -> sum
  | Arithmetic (op, left, right) -> (
      match (simplify_sum left, simplify_sum right) with
      | Number a, Number b -> Number (apply op a b)
      | left, right -> Arithmetic (op, left, right))

let rec simplify = function
  | All parts -> (
      match simplify_parts ~neutral:true parts with
      | None -> Constant false
      | Some [] -> Constant true
      | Some [ part ] -> part
      | Some parts -> All parts)
  | Any parts -> (
      match simplify_parts ~neutral:false parts with
      | None -> Constant true
      | Some [] -> Constant false
      | Some [ part ] -> part
      | Some parts -> Any parts)
  | Not part -> (
      match simplify part with
      | Constant value -> Constant (not value)
      | Not part -> part
      | Compare (op, left, right) -> Compare (negated op, left, right)
      | part -> Not part)
  | Compare (op, left, right) -> (
      match (simplify_sum left, simplify_sum right) with
      | Number a, Number b -> Constant (holds op a b)
      | (Number _ as left), right -> Compare (mirrored op, right, left)
      | left, right -> Compare (op, left, right))
  | Between { low; high; _ } when low > high -> Constant false
  | Between { value; low; high } -> (
      match simplify_sum value with
      | Number value -> Constant (is_between low high value)
      | value -> Between { value; low; high })
  | One_of (field, values) -> (
      match List.sort_uniq String.compare values with [ value ] -> Is (field, value) | values -> One_of (field, values))
  | (Constant _ | Is _ | Has_tag _ | Blocks _) as rule -> rule

(** The parts of an [All], whose neutral constant is true, or of an [Any]; [None] if the other constant decides them. *)
and simplify_parts ~neutral parts =
  let rec go kept = function
    | [] -> Some (List.rev kept)
    | part :: rest -> (
        match simplify part with
        | Constant value -> if Bool.equal value neutral then go kept rest else None
        | All nested when neutral -> go (List.rev_append nested kept) rest
        | Any nested when not neutral -> go (List.rev_append nested kept) rest
        | part -> go (part :: kept) rest)
  in
  go [] parts

(* Writing *)

let rec add_sum text = function
  | Number value -> Buffer.add_string text (Int.to_string value)
  | Field field -> Buffer.add_string text (name_of_number_field field)
  | Arithmetic (op, left, right) -> Printf.bprintf text "%a %s %a" add_sum left (symbol_of_operator op) add_sum right

let rec add_rule text = function
  | Constant value -> Buffer.add_string text (Bool.to_string value)
  | All parts ->
      let add_part text = function Any _ as part -> add_in_brackets text part | part -> add_rule text part in
      add_joined text " and " add_part parts
  | Any parts -> add_joined text " or " add_rule parts
  | Not ((All _ | Any _) as part) -> Printf.bprintf text "not %a" add_in_brackets part
  | Not part -> Printf.bprintf text "not %a" add_rule part
  | Compare (op, left, right) -> Printf.bprintf text "%a %s %a" add_sum left (symbol_of_comparison op) add_sum right
  | Between { value; low; high } -> Printf.bprintf text "between(%a, %d, %d)" add_sum value low high
  | Is (field, value) -> Printf.bprintf text "%s == \"%s\"" (name_of_text_field field) value
  | One_of (field, values) -> Printf.bprintf text "%s in (\"%s\")" (name_of_text_field field) (String.concat "\", \"" values)
  | Has_tag tag -> Printf.bprintf text "tag has \"%s\"" tag
  | Blocks category -> Printf.bprintf text "blocks(%d)" category

and add_in_brackets text rule = Printf.bprintf text "(%a)" add_rule rule

and add_joined text separator add parts =
  List.iteri
    (fun i part ->
      if i > 0 then Buffer.add_string text separator;
      add text part)
    parts

let to_string rule =
  let text = Buffer.create 256 in
  add_rule text rule;
  Buffer.contents text
