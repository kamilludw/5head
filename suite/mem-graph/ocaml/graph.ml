type node = {
  id : int;
  score : int;
  neighbours : node Dynarray.t;
  mutable seen_by : int;  (** the number of the last search that reached this node *)
}

type t = { nodes : node array; mutable links : int; mutable next_id : int; mutable searches : int }

let draw_node rng id = { id; score = Rng.below rng 1000; neighbours = Dynarray.create (); seen_by = 0 }

let draw_from rng nodes = nodes.(Rng.below rng (Array.length nodes))

let draw_neighbour rng node =
  let count = Dynarray.length node.neighbours in
  if count = 0 then None else Some (Dynarray.get node.neighbours (Rng.below rng count))

(** The last neighbour moves into the gap. *)
let remove_neighbour node neighbour =
  match Dynarray.find_index (fun other -> other == neighbour) node.neighbours with
  | None -> invalid_arg "Graph.remove_neighbour: links go both ways"
  | Some at ->
      Dynarray.set node.neighbours at (Dynarray.get_last node.neighbours);
      Dynarray.remove_last node.neighbours

let link graph a b =
  if not (a == b || Dynarray.memq b a.neighbours) then begin
    Dynarray.add_last a.neighbours b;
    Dynarray.add_last b.neighbours a;
    graph.links <- graph.links + 1
  end

let unlink graph a b =
  remove_neighbour a b;
  remove_neighbour b a;
  graph.links <- graph.links - 1

let link_randomly graph rng node times =
  for _ = 1 to times do
    link graph node (draw_from rng graph.nodes)
  done

let make rng size =
  let graph = { nodes = Array.init size (draw_node rng); links = 0; next_id = size; searches = 0 } in
  Array.iter (fun node -> link_randomly graph rng node 4) graph.nodes;
  graph

let rewire graph rng =
  let node = draw_from rng graph.nodes in
  match draw_neighbour rng node with
  | None -> ()
  | Some old ->
      let target = draw_from rng graph.nodes in
      unlink graph node old;
      link graph node target

(** Puts a new node in the place of an old one. *)
let replace graph rng place =
  let old = graph.nodes.(place) in
  let node = draw_node rng graph.next_id in
  graph.next_id <- graph.next_id + 1;
  graph.nodes.(place) <- node;
  Dynarray.iter (fun neighbour -> remove_neighbour neighbour old) old.neighbours;
  graph.links <- graph.links - Dynarray.length old.neighbours;
  link_randomly graph rng node 8

(** The nodes around [start], breadth first; stops at [limit] nodes. *)
let search graph start limit =
  graph.searches <- graph.searches + 1;
  let found = Dynarray.create () in
  let visit node =
    if node.seen_by <> graph.searches && Dynarray.length found < limit then begin
      node.seen_by <- graph.searches;
      Dynarray.add_last found node
    end
  in
  visit start;
  let next = ref 0 in
  while !next < Dynarray.length found && Dynarray.length found < limit do
    Dynarray.iter visit (Dynarray.get found !next).neighbours;
    incr next
  done;
  found

let neighbour_score node = Dynarray.fold_left (fun total neighbour -> total + neighbour.score) 0 node.neighbours

(** The node whose neighbours have the highest total score, and that score. *)
let find_hub nodes =
  let better (hub, total) node =
    let score = neighbour_score node in
    if score > total || (score = total && node.id < hub.id) then (node, score) else (hub, total)
  in
  let first = Dynarray.get nodes 0 in
  Dynarray.fold_left better (first, neighbour_score first) nodes
