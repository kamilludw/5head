open Language

let loops = 1500
let variables = [| "a"; "b"; "c"; "d" |]
let counters = [| "i"; "j" |]
let helpers = [| "first"; "second" |]

(** How many primes are below [limit], [limit - 1], ...: [rounds] limits. *)
let primes =
  let limit = Variable "limit" in
  let n = Variable "n" in
  let multiple = Variable "multiple" in
  let main =
    [
      Set ("total", Number 0);
      While
        ( less (Number 0) (Variable "rounds"),
          [
            increase "total" (Call ("sieve", [ limit ]));
            increase "limit" (Number (-1));
            increase "rounds" (Number (-1));
          ] );
      Return (Variable "total");
    ]
  in
  let count_and_mark =
    [
      increase "count" (Number 1);
      Set ("multiple", Binary (Opcode.mul, n, n));
      While (less multiple limit, [ Store { index = multiple; value = Number 1 }; increase "multiple" n ]);
    ]
  in
  let sieve =
    [
      Set ("n", Number 0);
      While (less n limit, [ Store { index = n; value = Number 0 }; increase "n" (Number 1) ]);
      Set ("count", Number 0);
      Set ("n", Number 2);
      While
        (less n limit, [ If { condition = Not (Load n); yes = count_and_mark; no = [] }; increase "n" (Number 1) ]);
      Return (Variable "count");
    ]
  in
  [
    { name = "primes"; parameters = [ "limit"; "rounds" ]; body = main };
    { name = "sieve"; parameters = [ "limit" ]; body = sieve };
  ]

let fib =
  let n = Variable "n" in
  let before distance = Call ("fib", [ Binary (Opcode.sub, n, Number distance) ]) in
  let body =
    [ If { condition = less n (Number 2); yes = [ Return n ]; no = [] }; Return (Binary (Opcode.add, before 1, before 2)) ]
  in
  [ { name = "fib"; parameters = [ "n" ]; body } ]

let pick rng from = from.(Rng.below rng (Array.length from))

(** Draws an expression over the variables; only with [calls] does it call the helpers. *)
let rec draw_expression rng ~known ~calls depth =
  if depth = 0 || Rng.below rng 4 = 0 then
    if Rng.below rng 3 = 0 then Number (Rng.below rng 2000 - 1000) else Variable (pick rng known)
  else
    let draw_part () = draw_expression rng ~known ~calls (depth - 1) in
    match Rng.below rng 12 with
    | 0 -> Load (draw_part ())
    | 1 -> Not (draw_part ())
    | 2 when calls ->
        let target = pick rng helpers in
        let first = draw_part () in
        let second = draw_part () in
        Call (target, [ first; second ])
    | _ ->
        let operation = Opcode.add + Rng.below rng (Opcode.equal - Opcode.add + 1) in
        let left = draw_part () in
        let right = draw_part () in
        Binary (operation, left, right)

(** [around] are the counters of the loops around. *)
let rec draw_statements rng ~nesting ~around count =
  List.concat (List.init count (fun _ -> draw_statement rng ~nesting ~around))

(** A loop is two statements. *)
and draw_statement rng ~nesting ~around =
  let draw = draw_expression rng ~known:(Array.append variables around) ~calls:true in
  match Rng.below rng 8 with
  | 0 ->
      let index = draw 2 in
      let value = draw 2 in
      [ Store { index; value } ]
  | (1 | 2) when nesting < 2 ->
      let condition = draw 2 in
      let yes_count = 1 + Rng.below rng 3 in
      let yes = draw_statements rng ~nesting:(nesting + 1) ~around yes_count in
      let no_count = Rng.below rng 3 in
      let no = draw_statements rng ~nesting:(nesting + 1) ~around no_count in
      [ If { condition; yes; no } ]
  | 3 when nesting < 2 ->
      let counter = counters.(nesting) in
      let rounds = 2 + Rng.below rng 5 in
      let count = 1 + Rng.below rng 3 in
      let body = draw_statements rng ~nesting:(nesting + 1) ~around:(Array.append around [| counter |]) count in
      [
        Set (counter, Number 0);
        While (less (Variable counter) (Number rounds), body @ [ increase counter (Number 1) ]);
      ]
  | _ ->
      let name = pick rng variables in
      [ Set (name, draw 3) ]

let draw_helper rng name =
  let draw = draw_expression rng ~known:[| "x"; "y" |] ~calls:false in
  let condition = draw 2 in
  let early = draw 3 in
  let late = draw 3 in
  { name; parameters = [ "x"; "y" ]; body = [ If { condition; yes = [ Return early ]; no = [] }; Return late ] }

let draw_program rng =
  let drawn_helpers = List.map (draw_helper rng) (Array.to_list helpers) in
  let draw_start n =
    let known = Array.append [| "seed" |] (Array.sub variables 0 n) in
    Set (variables.(n), draw_expression rng ~known ~calls:true 1)
  in
  let start = List.init (Array.length variables) draw_start in
  let count = 4 + Rng.below rng 4 in
  let repeated = draw_statements rng ~nesting:0 ~around:[| "n" |] count in
  let main_loop = While (less (Variable "n") (Number loops), repeated @ [ increase "n" (Number 1) ]) in
  let xor left right = Binary (Opcode.xor, left, right) in
  let mixed = xor (xor (xor (Variable "a") (Variable "b")) (Variable "c")) (Variable "d") in
  let body = start @ [ Set ("n", Number 0); main_loop; Return (xor mixed (Load (Variable "a"))) ] in
  { name = "main"; parameters = [ "seed" ]; body } :: drawn_helpers
