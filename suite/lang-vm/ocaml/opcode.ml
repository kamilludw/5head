(* The numbers in the bytecode; the operands of an instruction follow it. *)

let push = 0 (* number *)
let get = 1 (* slot *)
let set = 2 (* slot *)
let load = 3
let store = 4
let add = 5
let sub = 6
let mul = 7
let div = 8
let rem = 9
let and_ = 10
let or_ = 11
let xor = 12
let shl = 13
let shr = 14
let less = 15
let equal = 16
let not_ = 17
let jump = 18 (* address *)
let jump_if_zero = 19 (* address *)
let call = 20 (* address, number of arguments *)
let enter = 21 (* number of variables besides the parameters *)
let return = 22
