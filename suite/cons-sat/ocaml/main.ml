let random_formulas = 8
let random_variables = 110
let random_clauses = 468
let colourings = 10
let screen_count = 120
let creative_count = 3
let pairs_in_sight = 276
let pigeons = 8
let holes = 7
let decision_limit = 20_000

(* The literal [2 * v] says that variable [v] is true, [2 * v + 1] that it is false. *)

type formula = { variables : int; clauses : int array array }

let is_true variable = 2 * variable
let is_false variable = (2 * variable) + 1
let negate literal = literal lxor 1

let draw_random rng =
  let rec draw_clause count literals =
    if count = 3 then Array.of_list (List.rev literals)
    else
      let variable = Rng.below rng random_variables in
      if List.exists (fun literal -> literal / 2 = variable) literals then draw_clause count literals
      else
        let literal = if Rng.below rng 2 = 0 then is_true variable else is_false variable in
        draw_clause (count + 1) (literal :: literals)
  in
  { variables = random_variables; clauses = Array.init random_clauses (fun _ -> draw_clause 0 []) }

(** Screens in sight of each other must not show the same creative. *)
let draw_colouring rng =
  let shows screen creative = (creative_count * screen) + creative in
  let shows_one screen = Array.init creative_count (fun creative -> is_true (shows screen creative)) in
  let draw_pair _ =
    let a = Rng.below rng screen_count in
    let b = (a + 1 + Rng.below rng (screen_count - 1)) mod screen_count in
    Array.init creative_count (fun creative -> [| is_false (shows a creative); is_false (shows b creative) |])
  in
  let pairs = List.init pairs_in_sight draw_pair in
  {
    variables = screen_count * creative_count;
    clauses = Array.concat ([| [| is_true (shows 0 0) |] |] :: Array.init screen_count shows_one :: pairs);
  }

(** One creative more than there are slots; no two may share one. *)
let draw_pigeonhole rng =
  let variables = Array.init (pigeons * holes) Fun.id in
  for k = Array.length variables - 1 downto 1 do
    let other = Rng.below rng (k + 1) in
    let variable = variables.(k) in
    variables.(k) <- variables.(other);
    variables.(other) <- variable
  done;
  let takes pigeon hole = variables.((holes * pigeon) + hole) in
  let takes_one pigeon = Array.init holes (fun hole -> is_true (takes pigeon hole)) in
  let not_both hole a b = [| is_false (takes a hole); is_false (takes b hole) |] in
  let exclusions hole =
    Array.concat (List.init pigeons (fun a -> Array.init (pigeons - a - 1) (fun k -> not_both hole a (a + 1 + k))))
  in
  { variables = Array.length variables; clauses = Array.concat (Array.init pigeons takes_one :: List.init holes exclusions) }

type outcome = Holds | Cannot_hold | Gave_up

let number_of_outcome = function Holds -> 0 | Cannot_hold -> 1 | Gave_up -> 2

type value = Unset | True | False

(** What became of a clause when one of its watched literals turned false. *)
type visit = Moved | Kept | Conflict

type decision = {
  mark : int;  (** the length of the trail before it *)
  turned : bool;  (** whether the other value has failed already *)
}

type solver = {
  mutable decisions : int;
  mutable propagated : int;
  mutable conflicts : int;
  values : value array;  (** per literal *)
  clauses : int array array;
  watches : int Dynarray.t array;  (** per literal, the clauses that have it in one of their first two places *)
  trail : int Dynarray.t;  (** the literals set, in order *)
  mutable propagated_up_to : int;  (** how much of the trail has been propagated *)
  undecided : decision Stack.t;
  preferences : int array;  (** the literal to try first for each variable, in the order in which they are decided *)
}

let make_solver { variables; clauses } =
  let watches = Array.init (2 * variables) (fun _ -> Dynarray.create ()) in
  let points = Array.make (2 * variables) 0 in
  Array.iteri
    (fun c clause ->
      let length = Array.length clause in
      Array.iter (fun literal -> points.(literal) <- points.(literal) + (64 lsr length)) clause;
      if length >= 2 then begin
        Dynarray.add_last watches.(clause.(0)) c;
        Dynarray.add_last watches.(clause.(1)) c
      end)
    clauses;
  let prefer v = if points.(is_true v) >= points.(is_false v) then is_true v else is_false v in
  let points_of_both literal = points.(literal) + points.(negate literal) in
  let preferences = Array.init variables prefer in
  Array.sort
    (fun a b -> match Int.compare (points_of_both b) (points_of_both a) with 0 -> Int.compare a b | order -> order)
    preferences;
  {
    decisions = 0;
    propagated = 0;
    conflicts = 0;
    values = Array.make (2 * variables) Unset;
    clauses = Array.map Array.copy clauses;
    watches;
    trail = Dynarray.create ();
    propagated_up_to = 0;
    undecided = Stack.create ();
    preferences;
  }

let set solver literal =
  solver.values.(literal) <- True;
  solver.values.(negate literal) <- False;
  Dynarray.add_last solver.trail literal

let swap clause a b =
  let literal = clause.(a) in
  clause.(a) <- clause.(b);
  clause.(b) <- literal

(** The first place from [k] on whose literal is not false. *)
let rec find_open values clause k =
  if k = Array.length clause then None
  else match values.(clause.(k)) with False -> find_open values clause (k + 1) | Unset | True -> Some k

let visit solver c false_literal =
  let { values; watches; _ } = solver in
  let clause = solver.clauses.(c) in
  if clause.(0) = false_literal then swap clause 0 1;
  let first = clause.(0) in
  match values.(first) with
  | True -> Kept
  | (Unset | False) as value -> (
      match (find_open values clause 2, value) with
      | Some k, _ ->
          swap clause 1 k;
          Dynarray.add_last watches.(clause.(1)) c;
          Moved
      | None, False -> Conflict
      | None, _ ->
          solver.propagated <- solver.propagated + 1;
          set solver first;
          Kept)

(** Visits the clauses that watch the literal, and takes those that moved off its list; false on a conflict. *)
let visit_watchers solver false_literal =
  (* Nothing joins this list on the way: a clause only moves to a literal that is not false. *)
  let watchers = solver.watches.(false_literal) in
  let count = Dynarray.length watchers in
  let rec go k kept has_conflict =
    if k = count then begin
      Dynarray.truncate watchers kept;
      not has_conflict
    end
    else
      let c = Dynarray.get watchers k in
      match if has_conflict then Kept else visit solver c false_literal with
      | Moved -> go (k + 1) kept false
      | (Kept | Conflict) as visit ->
          Dynarray.set watchers kept c;
          go (k + 1) (kept + 1) (has_conflict || match visit with Conflict -> true | Moved | Kept -> false)
  in
  go 0 0 false

(** Sets all that follows from the trail; false on a conflict. *)
let rec propagate solver =
  let next = solver.propagated_up_to in
  next = Dynarray.length solver.trail
  || begin
       solver.propagated_up_to <- next + 1;
       visit_watchers solver (negate (Dynarray.get solver.trail next)) && propagate solver
     end

(** Goes back to the last decision with a value left to try, and tries it; false if there is none. *)
let rec turn_last_decision solver =
  match Stack.pop_opt solver.undecided with
  | None -> false
  | Some { mark; turned } ->
      let decided = Dynarray.get solver.trail mark in
      while Dynarray.length solver.trail > mark do
        let literal = Dynarray.pop_last solver.trail in
        solver.values.(literal) <- Unset;
        solver.values.(negate literal) <- Unset
      done;
      solver.propagated_up_to <- mark;
      if turned then turn_last_decision solver
      else begin
        Stack.push { mark; turned = true } solver.undecided;
        set solver (negate decided);
        true
      end

(** Propagates, turning decisions round as long as there is a conflict; false if none is left to turn. *)
let rec settle solver =
  propagate solver
  || begin
       solver.conflicts <- solver.conflicts + 1;
       turn_last_decision solver && settle solver
     end

(** Sets the clauses of one literal; false if two of them contradict each other. *)
let set_units solver =
  let set_unit = function
    | [| literal |] -> (
        match solver.values.(literal) with
        | True -> true
        | False -> false
        | Unset ->
            set solver literal;
            true)
    | _ -> true
  in
  Array.for_all set_unit solver.clauses

let is_unset solver literal = match solver.values.(literal) with Unset -> true | True | False -> false

let solve solver =
  let rec search () =
    if not (settle solver) then Cannot_hold
    else
      match Array.find_opt (is_unset solver) solver.preferences with
      | None -> Holds
      | Some _ when solver.decisions = decision_limit -> Gave_up
      | Some next ->
          solver.decisions <- solver.decisions + 1;
          Stack.push { mark = Dynarray.length solver.trail; turned = false } solver.undecided;
          set solver next;
          search ()
  in
  if set_units solver then search () else Cannot_hold

let hash_solution hash formula =
  let solver = make_solver formula in
  let outcome = solve solver in
  List.iter (Hash.add hash) [ number_of_outcome outcome; solver.decisions; solver.propagated; solver.conflicts ];
  match outcome with
  | Cannot_hold | Gave_up -> ()
  | Holds ->
      let holds literal = match solver.values.(literal) with True -> true | Unset | False -> false in
      let count_satisfied count clause = if Array.exists holds clause then count + 1 else count in
      Hash.add hash (Array.fold_left count_satisfied 0 formula.clauses);
      for v = 0 to formula.variables - 1 do
        Hash.add hash (Bool.to_int (holds (is_true v)))
      done

let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to random_formulas do
        hash_solution hash (draw_random rng)
      done;
      for _ = 1 to colourings do
        hash_solution hash (draw_colouring rng)
      done;
      hash_solution hash (draw_pigeonhole rng);
      Hash.value hash)
