open Language
module Table = Hashtbl.Make (String)

type t = {
  code : int Dynarray.t;
  addresses : int Table.t;
  mutable calls : (int * string) list;  (** Operands that wait for the address of a function. *)
  slots : int Table.t;  (** Of the function at hand. *)
}

let emit compiler words = Dynarray.append_list compiler.code words
let here compiler = Dynarray.length compiler.code

(** Returns where the address belongs; [land_here] fills it in. *)
let emit_jump compiler opcode =
  emit compiler [ opcode; 0 ];
  here compiler - 1

let land_here compiler at = Dynarray.set compiler.code at (here compiler)

let slot_of compiler name =
  match Table.find_opt compiler.slots name with
  | Some slot -> slot
  | None ->
      let slot = Table.length compiler.slots in
      Table.add compiler.slots name slot;
      slot

let rec add_expression compiler = function
  | Number value -> emit compiler [ Opcode.push; value ]
  | Variable name -> emit compiler [ Opcode.get; Table.find compiler.slots name ]
  | Load index ->
      add_expression compiler index;
      emit compiler [ Opcode.load ]
  | Not operand ->
      add_expression compiler operand;
      emit compiler [ Opcode.not_ ]
  | Call (target, args) ->
      List.iter (add_expression compiler) args;
      compiler.calls <- (here compiler + 1, target) :: compiler.calls;
      emit compiler [ Opcode.call; 0; List.length args ]
  | Binary (operation, left, right) ->
      add_expression compiler left;
      add_expression compiler right;
      emit compiler [ operation ]

let rec add_statement compiler = function
  | Set (name, value) ->
      add_expression compiler value;
      emit compiler [ Opcode.set; slot_of compiler name ]
  | Store { index; value } ->
      add_expression compiler index;
      add_expression compiler value;
      emit compiler [ Opcode.store ]
  | If { condition; yes; no = [] } ->
      add_expression compiler condition;
      let to_end = emit_jump compiler Opcode.jump_if_zero in
      List.iter (add_statement compiler) yes;
      land_here compiler to_end
  | If { condition; yes; no } ->
      add_expression compiler condition;
      let to_no = emit_jump compiler Opcode.jump_if_zero in
      List.iter (add_statement compiler) yes;
      let to_end = emit_jump compiler Opcode.jump in
      land_here compiler to_no;
      List.iter (add_statement compiler) no;
      land_here compiler to_end
  | While (condition, body) ->
      let start = here compiler in
      add_expression compiler condition;
      let to_end = emit_jump compiler Opcode.jump_if_zero in
      List.iter (add_statement compiler) body;
      emit compiler [ Opcode.jump; start ];
      land_here compiler to_end
  | Return value ->
      add_expression compiler value;
      emit compiler [ Opcode.return ]

let add_definition compiler { name; parameters; body } =
  Table.add compiler.addresses name (here compiler);
  Table.reset compiler.slots;
  List.iteri (fun slot parameter -> Table.add compiler.slots parameter slot) parameters;
  emit compiler [ Opcode.enter; 0 ];
  let variable_count = here compiler - 1 in
  List.iter (add_statement compiler) body;
  emit compiler [ Opcode.push; 0; Opcode.return ];
  Dynarray.set compiler.code variable_count (Table.length compiler.slots - List.length parameters)

let compile program =
  let compiler = { code = Dynarray.create (); addresses = Table.create 16; calls = []; slots = Table.create 16 } in
  List.iter (add_definition compiler) program;
  List.iter (fun (at, target) -> Dynarray.set compiler.code at (Table.find compiler.addresses target)) compiler.calls;
  Dynarray.to_array compiler.code
