type expression =
  | Number of int
  | Variable of string
  | Load of expression
  | Not of expression
  | Call of string * expression list
  | Binary of int * expression * expression  (** The opcode is one from [Opcode.add] to [Opcode.equal]. *)

type statement =
  | Set of string * expression
  | Store of { index : expression; value : expression }
  | If of { condition : expression; yes : statement list; no : statement list }
  | While of expression * statement list
  | Return of expression

type definition = { name : string; parameters : string list; body : statement list }

let less left right = Binary (Opcode.less, left, right)

(** Adds the value to the variable. *)
let increase name value = Set (name, Binary (Opcode.add, Variable name, value))
