(* From JSON to typed values and back. *)

type t = Yojson.Basic.t

exception Error of string

let kind_of : t -> string = function
  | `Null -> "null"
  | `Bool _ -> "a boolean"
  | `Int _ -> "an integer"
  | `Float _ -> "a float"
  | `String _ -> "a string"
  | `Assoc _ -> "an object"
  | `List _ -> "an array"

let fail expected json = raise (Error (Printf.sprintf "expected %s, found %s" expected (kind_of json)))
let to_int = function `Int n -> n | json -> fail "an integer" json

let to_natural json =
  let n = to_int json in
  if n < 0 then raise (Error "expected a number from 0 on") else n

let to_string = function `String text -> text | json -> fail "a string" json
let to_list to_item = function `List items -> List.map to_item items | json -> fail "an array" json
let to_option to_value = function `Null -> None | json -> Some (to_value json)

let to_pair to_item = function
  | `List [ first; second ] -> (to_item first, to_item second)
  | json -> fail "an array of two" json

let to_bool = function `Bool b -> b | json -> fail "a boolean" json
let to_members = function `Assoc members -> members | json -> fail "an object" json

(** Converts the member with that name; a missing one is null. *)
let member name to_value members =
  let rec find = function [] -> `Null | (key, value) :: rest -> if String.equal key name then value else find rest in
  try to_value (find members) with Error message -> raise (Error (name ^ ": " ^ message))

let of_int n : t = `Int n
let of_string text : t = `String text
let of_pair of_item (first, second) : t = `List [ of_item first; of_item second ]
let of_list of_item items : t = `List (List.map of_item items)
let of_option of_value = function None -> `Null | Some value -> of_value value

(** An object without the members that are null. *)
let compact members : t = `Assoc (List.filter (fun (_, value) -> match value with `Null -> false | _ -> true) members)
