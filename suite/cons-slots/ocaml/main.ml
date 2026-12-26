let loop_count = 250
let node_limit = 2_000
let advertiser_count = 16

(** The categories used here; few, so that they get in each other's way. *)
let category_count = 12

let lengths = [| 10; 10; 10; 15; 15; 20 |]

(** A creative may leave this much of its slot unused. *)
let slack_seconds = 5

type creative = {
  advertiser : int;
  category : int;
  seconds : int;
  most : int;  (** plays in one pass of the loop *)
  least : int;
}

type pin = { slot : int; creative : int }

(** A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits an integer. *)
type loop = {
  slot_seconds : int array;
  creatives : creative array;
  blocked_categories : int;  (** bit [c] is set if category [c] may not run on this screen *)
  exclusions : (int * int) list;  (** pairs of categories that may not share a loop *)
  pins : pin list;
}

type outcome = Solved | Infeasible | Gave_up

let number_of_outcome = function Solved -> 0 | Infeasible -> 1 | Gave_up -> 2
let contains set k = (set lsr k) land 1 = 1
let fits creative slot_seconds = creative.seconds <= slot_seconds && slot_seconds <= creative.seconds + slack_seconds
let draw_seconds rng = lengths.(Rng.below rng (Array.length lengths))

let draw_creative rng categories blocked_categories loops_per_hour =
  let advertiser = Rng.below rng advertiser_count in
  let seconds = draw_seconds rng in
  let most = (10 + Rng.below rng 30) / loops_per_hour in
  let guaranteed = Int.max 0 (Rng.below rng 8 - 5) in
  let category = categories.(advertiser) in
  (* Nobody guarantees plays that a cap or the screen forbids. *)
  let least = if contains blocked_categories category then 0 else Int.min guaranteed most in
  { advertiser; category; seconds; most; least }

let draw_exclusion rng =
  let category = Rng.below rng category_count in
  (category, (category + 1 + Rng.below rng (category_count - 1)) mod category_count)

let draw_loop rng blocked_categories =
  let slot_seconds = Array.init (20 + Rng.below rng 9) (fun _ -> draw_seconds rng) in
  let loops_per_hour = 3600 / Array.fold_left ( + ) 0 slot_seconds in
  let categories = Array.init advertiser_count (fun _ -> Rng.below rng category_count) in
  let creatives =
    Array.init (24 + Rng.below rng 9) (fun _ -> draw_creative rng categories blocked_categories loops_per_hour)
  in
  let exclusions = List.init 2 (fun _ -> draw_exclusion rng) in
  let rec draw_pins count pins =
    if count = 0 then List.rev pins
    else
      let creative = Rng.below rng (Array.length creatives) in
      let slot = Rng.below rng (Array.length slot_seconds) in
      let is_free = not (List.exists (fun pin -> pin.slot = slot) pins) in
      let is_kept = is_free && fits creatives.(creative) slot_seconds.(slot) in
      draw_pins (count - 1) (if is_kept then { slot; creative } :: pins else pins)
  in
  let pins = draw_pins (Rng.below rng 4) [] in
  { slot_seconds; creatives; blocked_categories; exclusions; pins }

(** Backtracking with forward checking: every open slot keeps the set of creatives that may still go there. *)
type solver = {
  mutable nodes : int;
  loop : loop;
  placed : int option array;  (** creative in each slot *)
  domains : int array;
  plays : int array;
  trail : (int * int) Stack.t;  (** slots and their domains as they were before each change, to undo it *)
  same_category : int array;  (** for each creative, those it keeps out of the next slot *)
  same_advertiser : int array;  (** and of the next two *)
  excluded : int array;  (** and of the whole loop *)
}

(** The set of creatives that pass the test, as bits. *)
let set_of creatives test =
  let set = ref 0 in
  Array.iteri (fun c creative -> if test creative then set := !set lor (1 lsl c)) creatives;
  !set

let make_solver loop =
  let { slot_seconds; creatives; blocked_categories; exclusions; _ } = loop in
  let sets test = Array.map (fun a -> set_of creatives (test a)) creatives in
  let may_run c = c.most > 0 && not (contains blocked_categories c.category) in
  let exclude a b =
    List.exists (fun (x, y) -> (a.category = x && b.category = y) || (a.category = y && b.category = x)) exclusions
  in
  {
    nodes = 0;
    loop;
    placed = Array.map (fun _ -> None) slot_seconds;
    domains = Array.map (fun seconds -> set_of creatives (fun c -> fits c seconds && may_run c)) slot_seconds;
    plays = Array.map (fun _ -> 0) creatives;
    trail = Stack.create ();
    same_category = sets (fun a b -> a.category = b.category);
    same_advertiser = sets (fun a b -> a.advertiser = b.advertiser);
    excluded = sets exclude;
  }

(** The open slot with the fewest candidates; the first of equals. *)
let tightest_slot solver =
  let tightest = ref None in
  let fewest = ref Int.max_int in
  for slot = 0 to Array.length solver.placed - 1 do
    if Option.is_none solver.placed.(slot) then begin
      let candidates = Int.popcount solver.domains.(slot) in
      if candidates < !fewest then begin
        tightest := Some slot;
        fewest := candidates
      end
    end
  done;
  !tightest

let owed_creatives solver =
  let owed = ref 0 in
  Array.iteri (fun c creative -> if solver.plays.(c) < creative.least then owed := !owed lor (1 lsl c)) solver.loop.creatives;
  !owed

(** Fills a slot and narrows the open ones; false if one of them has no candidate left. *)
let place solver slot c =
  let size = Array.length solver.placed in
  solver.placed.(slot) <- Some c;
  solver.plays.(c) <- solver.plays.(c) + 1;
  let used_up = if solver.plays.(c) = solver.loop.creatives.(c).most then 1 lsl c else 0 in
  let barred_at other =
    let apart = Int.abs (slot - other) in
    let distance = Int.min apart (size - apart) in
    let barred = used_up lor solver.excluded.(c) in
    let barred = if distance = 1 then barred lor solver.same_category.(c) else barred in
    if distance <= 2 then barred lor solver.same_advertiser.(c) else barred
  in
  let rec narrow other =
    if other = size then true
    else if Option.is_some solver.placed.(other) then narrow (other + 1)
    else
      let domain = solver.domains.(other) in
      let left = domain land lnot (barred_at other) in
      if left <> domain then begin
        Stack.push (other, domain) solver.trail;
        solver.domains.(other) <- left
      end;
      left <> 0 && narrow (other + 1)
  in
  narrow 0

let undo solver slot creative mark =
  while Stack.length solver.trail > mark do
    let other, domain = Stack.pop solver.trail in
    solver.domains.(other) <- domain
  done;
  solver.plays.(creative) <- solver.plays.(creative) - 1;
  solver.placed.(slot) <- None

(** How many slots pass the test and are open. *)
let count_open solver test =
  let count = ref 0 in
  for slot = 0 to Array.length solver.placed - 1 do
    if Option.is_none solver.placed.(slot) && test solver.domains.(slot) then incr count
  done;
  !count

(** Whether the open slots still have room for every play that is owed. *)
let meets_minimums solver =
  let open_slots = count_open solver (fun _ -> true) in
  let rec check c total_owed =
    if c = Array.length solver.plays then total_owed <= open_slots
    else
      let owed = solver.loop.creatives.(c).least - solver.plays.(c) in
      if owed <= 0 then check (c + 1) total_owed
      else count_open solver (fun domain -> contains domain c) >= owed && check (c + 1) (total_owed + owed)
  in
  check 0 0

let rec search solver =
  match tightest_slot solver with
  | None -> Solved
  | Some slot -> (
      let domain = solver.domains.(slot) in
      let owed = owed_creatives solver in
      match try_choices solver slot (domain land owed) with
      | Infeasible -> try_choices solver slot (domain land lnot owed)
      | outcome -> outcome)

and try_choices solver slot choices =
  if choices = 0 then Infeasible
  else if solver.nodes = node_limit then Gave_up
  else begin
    solver.nodes <- solver.nodes + 1;
    let mark = Stack.length solver.trail in
    let creative = Int.trailing_zeros choices in
    match if place solver slot creative && meets_minimums solver then search solver else Infeasible with
    | Infeasible ->
        undo solver slot creative mark;
        try_choices solver slot (choices land (choices - 1))
    | outcome -> outcome
  end

let solve solver =
  let place_pin { slot; creative } = contains solver.domains.(slot) creative && place solver slot creative in
  if List.for_all place_pin solver.loop.pins && meets_minimums solver then search solver else Infeasible

let () =
  let pool = Pool.make 2_000 5 in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to loop_count do
        let screen = pool.(Rng.below rng (Array.length pool)) in
        let solver = make_solver (draw_loop rng screen.blocked_categories) in
        let outcome = solve solver in
        Hash.add hash (number_of_outcome outcome);
        Hash.add hash solver.nodes;
        match outcome with
        | Solved -> Array.iter (Option.iter (Hash.add hash)) solver.placed
        | Infeasible | Gave_up -> ()
      done;
      Hash.value hash)
