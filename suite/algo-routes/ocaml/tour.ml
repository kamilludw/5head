(* A closed tour, improved step by step. *)

let move_limit = 120
let longest_run = 3

type t = {
  order : int array;  (** The first stop never moves. *)
  distances : Distances.t;
  mutable two_opt_moves : int;
  mutable or_opt_moves : int;
}

let nearest_neighbour (distances : Distances.t) =
  let is_visited = Array.make distances.size false in
  let find_nearest from =
    let nearest = ref 0 in
    let least = ref Int.max_int in
    for stop = 0 to distances.size - 1 do
      let distance = Distances.between distances from stop in
      if (not is_visited.(stop)) && distance < !least then (
        nearest := stop;
        least := distance)
    done;
    !nearest
  in
  let order = Array.make distances.size 0 in
  is_visited.(0) <- true;
  for n = 1 to distances.size - 1 do
    let nearest = find_nearest order.(n - 1) in
    order.(n) <- nearest;
    is_visited.(nearest) <- true
  done;
  order

let make distances = { order = nearest_neighbour distances; distances; two_opt_moves = 0; or_opt_moves = 0 }
let moves tour = tour.two_opt_moves + tour.or_opt_moves

(** The stop at a position; the last is followed by the first. *)
let at tour position = tour.order.(if position = Array.length tour.order then 0 else position)

let length tour =
  let total = ref 0 in
  for i = 0 to Array.length tour.order - 1 do
    total := !total + Distances.between tour.distances (at tour i) (at tour (i + 1))
  done;
  !total

(** Turns round what is from [first] to [last]. *)
let rec reverse (order : int array) first last =
  if first < last then (
    let stop = order.(first) in
    order.(first) <- order.(last);
    order.(last) <- stop;
    reverse order (first + 1) (last - 1))

let two_opt tour =
  let between = Distances.between tour.distances in
  let count = Array.length tour.order in
  for i = 0 to count - 1 do
    for j = i + 2 to count - 1 do
      if moves tour < move_limit then
        let a = at tour i in
        let b = at tour (i + 1) in
        let c = at tour j in
        let d = at tour (j + 1) in
        if between a c + between b d < between a b + between c d then (
          reverse tour.order (i + 1) j;
          tour.two_opt_moves <- tour.two_opt_moves + 1)
    done
  done

type landing = { target : int; is_turned : bool }

(** The leg where the run adds least to the tour, if that is a gain; the first of equals. *)
let find_landing tour start run =
  let between = Distances.between tour.distances in
  let stop = start + run in
  let before = at tour (start - 1) in
  let first = at tour start in
  let last = at tour (stop - 1) in
  let after = at tour stop in
  let least = ref (between before first + between last after - between before after) in
  let best = ref None in
  for i = 0 to Array.length tour.order - 1 do
    if i < start - 1 || i >= stop then (
      let from = at tour i in
      let next = at tour (i + 1) in
      let leg = between from next in
      let added = between from first + between last next - leg in
      if added < !least then (
        least := added;
        best := Some { target = i; is_turned = false });
      let added_turned = between from last + between first next - leg in
      if added_turned < !least then (
        least := added_turned;
        best := Some { target = i; is_turned = true }))
  done;
  !best

(** Turning the run and what it passes over swaps the two, but leaves both backwards. *)
let move_run order start run { target; is_turned } =
  if target < start then (
    let landing = target + 1 in
    let last = start + run - 1 in
    reverse order landing last;
    reverse order (landing + run) last;
    if not is_turned then reverse order landing (landing + run - 1))
  else
    let landing = target + 1 - run in
    reverse order start target;
    reverse order start (landing - 1);
    if not is_turned then reverse order landing target

let or_opt tour =
  for run = 1 to longest_run do
    for start = 1 to Array.length tour.order - run do
      if moves tour < move_limit then
        match find_landing tour start run with
        | None -> ()
        | Some landing ->
            move_run tour.order start run landing;
            tour.or_opt_moves <- tour.or_opt_moves + 1
    done
  done

let rec improve tour =
  let before = moves tour in
  two_opt tour;
  or_opt tour;
  if moves tour > before && moves tour < move_limit then improve tour
