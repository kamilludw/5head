let side = 200
let junctions = side * side
let spacing = 250
let main_every = 20
let main_pace = 2
let unreached = 0x7fffffff

type position = { x : int; y : int }

type t = {
  positions : position array;
  first_road : int array;  (** The roads that leave junction [n] go from [first_road.(n)] to before [first_road.(n + 1)]. *)
  ends : int array;
  costs : int array;
}

type road = { origin : int; destination : int; cost : int }

(** The cheapest ways from one junction to others. *)
type tree = { source : int; best : int array; previous : int array }

type route = { total : int; settled : int; path : int list }

let distance a b =
  let dx = Float.of_int (a.x - b.x) in
  let dy = Float.of_int (a.y - b.y) in
  let dx2 = dx *. dx in
  let dy2 = dy *. dy in
  Float.sqrt (dx2 +. dy2)

let draw_position rng node =
  let x = (spacing * (node mod side)) + Rng.below rng 151 in
  let y = (spacing * (node / side)) + Rng.below rng 151 in
  { x; y }

let draw_roads rng positions =
  let roads = Dynarray.create () in
  let connect a b ~pace ~fate =
    let cost = Float.to_int (Float.ceil (distance positions.(a) positions.(b))) * pace in
    if fate <> 19 then Dynarray.add_last roads { origin = a; destination = b; cost };
    if fate <> 18 then Dynarray.add_last roads { origin = b; destination = a; cost }
  in
  let draw_road a b ~missing =
    let fate = Rng.below rng 20 in
    if fate >= missing then connect a b ~pace:(3 + Rng.below rng 4) ~fate
  in
  let draw_or_main a b ~is_main =
    if is_main then connect a b ~pace:main_pace ~fate:0 else draw_road a b ~missing:3
  in
  for row = 0 to side - 1 do
    for column = 0 to side - 1 do
      let node = (row * side) + column in
      let has_right = column + 1 < side in
      let has_lower = row + 1 < side in
      if has_right then draw_or_main node (node + 1) ~is_main:(row mod main_every = 0);
      if has_lower then draw_or_main node (node + side) ~is_main:(column mod main_every = 0);
      if has_right && has_lower then draw_road node (node + side + 1) ~missing:17
    done
  done;
  roads

let make () =
  let rng = Rng.create 1 in
  let positions = Array.init junctions (draw_position rng) in
  let roads = draw_roads rng positions in
  let first_road = Array.make (junctions + 1) 0 in
  Dynarray.iter (fun { origin; _ } -> first_road.(origin + 1) <- first_road.(origin + 1) + 1) roads;
  for node = 1 to junctions do
    first_road.(node) <- first_road.(node) + first_road.(node - 1)
  done;
  let next = Array.copy first_road in
  let ends = Array.make (Dynarray.length roads) 0 in
  let costs = Array.make (Dynarray.length roads) 0 in
  Dynarray.iter
    (fun { origin; destination; cost } ->
      let slot = next.(origin) in
      next.(origin) <- slot + 1;
      ends.(slot) <- destination;
      costs.(slot) <- cost)
    roads;
  { positions; first_road; ends; costs }

let make_tree source =
  let best = Array.make junctions unreached in
  best.(source) <- 0;
  { source; best; previous = Array.make junctions 0 }

(** Takes the roads that leave [node], and queues every end that this gives a cheaper way, with the priority it gets. *)
let expand network tree queue node ~priority_of =
  let cost = tree.best.(node) in
  for road = network.first_road.(node) to network.first_road.(node + 1) - 1 do
    let destination = network.ends.(road) in
    let through = cost + network.costs.(road) in
    if through < tree.best.(destination) then (
      tree.best.(destination) <- through;
      tree.previous.(destination) <- node;
      Min_heap.push queue { priority = priority_of destination through; node = destination })
  done

let dijkstra network source =
  let tree = make_tree source in
  let queue = Min_heap.create () in
  let rec settle () =
    match Min_heap.pop queue with
    | None -> ()
    | Some { priority = cost; node } ->
        if cost = tree.best.(node) then expand network tree queue node ~priority_of:(fun _ through -> through);
        settle ()
  in
  Min_heap.push queue { priority = 0; node = source };
  settle ();
  tree

(** From the source to the target, both included; empty if there is no way. *)
let path_to tree target =
  let rec follow node path = if node = tree.source then node :: path else follow tree.previous.(node) (node :: path) in
  if tree.best.(target) = unreached then [] else follow target []

let a_star network source target =
  let tree = make_tree source in
  let is_settled = Array.make junctions false in
  let goal = network.positions.(target) in
  let bound node = main_pace * Float.to_int (distance network.positions.(node) goal) in
  let queue = Min_heap.create () in
  let rec settle count =
    match Min_heap.pop queue with
    | None -> count
    | Some { node; _ } when is_settled.(node) -> settle count
    | Some { node; _ } when node = target -> count + 1
    | Some { node; _ } ->
        is_settled.(node) <- true;
        expand network tree queue node ~priority_of:(fun destination through -> through + bound destination);
        settle (count + 1)
  in
  Min_heap.push queue { priority = bound source; node = source };
  let settled = settle 0 in
  { total = tree.best.(target); settled; path = path_to tree target }
