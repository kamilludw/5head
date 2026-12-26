let memory_words = 1024
let stack_words = 4096
let frame_words = 1024

type outcome = { result : int; steps : int }

(** To 32 bits, keeping the sign. *)
let wrap n = Int32.to_int (Int32.of_int n)

let address word = word land (memory_words - 1)

(* A pattern can't name a constant, so the numbers of [Opcode] are repeated here. *)
let execute (code : int array) args =
  let memory = Array.make memory_words 0 in
  let stack = Array.make stack_words 0 in
  (* Program counter and frame of every open call. *)
  let frames = Array.make frame_words 0 in
  List.iteri (fun slot arg -> stack.(slot) <- arg) args;
  let rec run steps pc top frame depth =
    let steps = steps + 1 in
    match code.(pc) with
    | 0 (* push *) ->
        stack.(top) <- code.(pc + 1);
        run steps (pc + 2) (top + 1) frame depth
    | 1 (* get *) ->
        stack.(top) <- stack.(frame + code.(pc + 1));
        run steps (pc + 2) (top + 1) frame depth
    | 2 (* set *) ->
        stack.(frame + code.(pc + 1)) <- stack.(top - 1);
        run steps (pc + 2) (top - 1) frame depth
    | 3 (* load *) ->
        stack.(top - 1) <- memory.(address stack.(top - 1));
        run steps (pc + 1) top frame depth
    | 4 (* store *) ->
        memory.(address stack.(top - 2)) <- stack.(top - 1);
        run steps (pc + 1) (top - 2) frame depth
    | 5 (* add *) ->
        stack.(top - 2) <- wrap (stack.(top - 2) + stack.(top - 1));
        run steps (pc + 1) (top - 1) frame depth
    | 6 (* sub *) ->
        stack.(top - 2) <- wrap (stack.(top - 2) - stack.(top - 1));
        run steps (pc + 1) (top - 1) frame depth
    | 7 (* mul *) ->
        stack.(top - 2) <- wrap (stack.(top - 2) * stack.(top - 1));
        run steps (pc + 1) (top - 1) frame depth
    | 8 (* div *) ->
        let divisor = stack.(top - 1) in
        stack.(top - 2) <- (if divisor = 0 then 0 else wrap (stack.(top - 2) / divisor));
        run steps (pc + 1) (top - 1) frame depth
    | 9 (* rem *) ->
        let divisor = stack.(top - 1) in
        stack.(top - 2) <- (if divisor = 0 then 0 else stack.(top - 2) mod divisor);
        run steps (pc + 1) (top - 1) frame depth
    | 10 (* and *) ->
        stack.(top - 2) <- stack.(top - 2) land stack.(top - 1);
        run steps (pc + 1) (top - 1) frame depth
    | 11 (* or *) ->
        stack.(top - 2) <- stack.(top - 2) lor stack.(top - 1);
        run steps (pc + 1) (top - 1) frame depth
    | 12 (* xor *) ->
        stack.(top - 2) <- stack.(top - 2) lxor stack.(top - 1);
        run steps (pc + 1) (top - 1) frame depth
    | 13 (* shl *) ->
        stack.(top - 2) <- wrap (stack.(top - 2) lsl (stack.(top - 1) land 31));
        run steps (pc + 1) (top - 1) frame depth
    | 14 (* shr *) ->
        stack.(top - 2) <- stack.(top - 2) asr (stack.(top - 1) land 31);
        run steps (pc + 1) (top - 1) frame depth
    | 15 (* less *) ->
        stack.(top - 2) <- Bool.to_int (stack.(top - 2) < stack.(top - 1));
        run steps (pc + 1) (top - 1) frame depth
    | 16 (* equal *) ->
        stack.(top - 2) <- Bool.to_int (stack.(top - 2) = stack.(top - 1));
        run steps (pc + 1) (top - 1) frame depth
    | 17 (* not *) ->
        stack.(top - 1) <- Bool.to_int (stack.(top - 1) = 0);
        run steps (pc + 1) top frame depth
    | 18 (* jump *) -> run steps code.(pc + 1) top frame depth
    | 19 (* jump-if-zero *) ->
        let next = if stack.(top - 1) = 0 then code.(pc + 1) else pc + 2 in
        run steps next (top - 1) frame depth
    | 20 (* call *) ->
        frames.(depth) <- pc + 3;
        frames.(depth + 1) <- frame;
        run steps code.(pc + 1) top (top - code.(pc + 2)) (depth + 2)
    | 21 (* enter *) ->
        let count = code.(pc + 1) in
        Array.fill stack top count 0;
        run steps (pc + 2) (top + count) frame depth
    | 22 (* return *) ->
        let result = stack.(top - 1) in
        if depth = 0 then { result; steps }
        else (
          stack.(frame) <- result;
          run steps frames.(depth - 2) (frame + 1) frames.(depth - 1) (depth - 2))
    | opcode -> failwith (Printf.sprintf "bad opcode %d at %d" opcode pc)
  in
  run 0 0 (List.length args) 0 0
