module Table = Hashtbl.Make (String)
module Ids = Hashtbl.Make (Int)

let daypart_starts = [ 0; 6; 10; 16; 20 ]
let campaign_count = 60

(** Impressions are allocated in blocks of this many. *)
let block = 1000

(** A screen in one daypart, with the blocks a week holds. *)
type slot = { screen : Pool.screen; daypart : int; capacity : int }

type campaign = {
  id : int;
  goal : int;
  countries : unit Table.t;
  venue_penalties : int Table.t;  (** what a block on each targeted venue costs on top of the screen's own price *)
  dayparts : int;  (** bit [d] is set if daypart [d] is targeted *)
  category : int;
}

type row = { slot : slot; blocks : int }
type allocation = { campaign : campaign; delivered : int; shortfall : int; cost : int; rows : row list }

module Network = struct
  type edge = { target : int; mutable residual : int; cost : int }

  type t = {
    edges : edge Dynarray.t;  (** in pairs: edge [e lxor 1] is the reverse of edge [e] and holds its flow *)
    adjacency : int Dynarray.t array;
    potentials : int array;
    levels : int array;  (** steps from the source over free edges, or [unreached] *)
    next_edge : int array;  (** per node, the first edge that the current blocking flow has not used up *)
  }

  let unreached = -1

  let create nodes =
    {
      edges = Dynarray.create ();
      adjacency = Array.init nodes (fun _ -> Dynarray.create ());
      potentials = Array.make nodes 0;
      levels = Array.make nodes unreached;
      next_edge = Array.make nodes 0;
    }

  let add_edge network source target ~capacity ~cost =
    let id = Dynarray.length network.edges in
    Dynarray.add_last network.edges { target; residual = capacity; cost };
    Dynarray.add_last network.edges { target = source; residual = 0; cost = -cost };
    Dynarray.add_last network.adjacency.(source) id;
    Dynarray.add_last network.adjacency.(target) (id + 1);
    id

  let flow_of network id = (Dynarray.get network.edges (id lxor 1)).residual
  let reduced_cost network node edge = edge.cost + network.potentials.(node) - network.potentials.(edge.target)

  (** Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach. *)
  let raise_potentials network source sink =
    let distances = Array.make (Array.length network.potentials) max_int in
    distances.(source) <- 0;
    let buckets = Dynarray.of_list [ Dynarray.of_list [ source ] ] in
    let relax node distance id =
      let edge = Dynarray.get network.edges id in
      if edge.residual > 0 then (
        let next = distance + reduced_cost network node edge in
        if next < distances.(edge.target) then (
          distances.(edge.target) <- next;
          while Dynarray.length buckets <= next do
            Dynarray.add_last buckets (Dynarray.create ())
          done;
          Dynarray.add_last (Dynarray.get buckets next) edge.target))
    in
    (* The bucket grows during the loop when an edge is free. *)
    let rec empty_bucket bucket distance i =
      if i < Dynarray.length bucket then (
        let node = Dynarray.get bucket i in
        if distances.(node) = distance then Dynarray.iter (relax node distance) network.adjacency.(node);
        empty_bucket bucket distance (i + 1))
    in
    let rec go distance =
      if distance < Dynarray.length buckets && distance < distances.(sink) then (
        empty_bucket (Dynarray.get buckets distance) distance 0;
        go (distance + 1))
    in
    go 0;
    let limit = distances.(sink) in
    limit < max_int
    && (Array.iteri
          (fun node distance -> network.potentials.(node) <- network.potentials.(node) + Int.min distance limit)
          distances;
        true)

  (** Numbers the nodes by steps from the source. False if none lead to the sink. *)
  let assign_levels network source sink =
    let { levels; _ } = network in
    Array.fill levels 0 (Array.length levels) unreached;
    levels.(source) <- 0;
    let queue = Queue.create () in
    Queue.add source queue;
    let rec go () =
      match Queue.take_opt queue with
      | None -> ()
      | Some node ->
          let visit id =
            let edge = Dynarray.get network.edges id in
            if edge.residual > 0 && levels.(edge.target) = unreached && reduced_cost network node edge = 0 then (
              levels.(edge.target) <- levels.(node) + 1;
              Queue.add edge.target queue)
          in
          Dynarray.iter visit network.adjacency.(node);
          go ()
    in
    go ();
    levels.(sink) <> unreached

  (** Sends up to [limit] from the node to the sink along free edges, one level at a time. *)
  let rec push network node sink limit =
    if node = sink then limit
    else
      let ids = network.adjacency.(node) in
      let leads_on edge =
        edge.residual > 0
        && network.levels.(edge.target) = network.levels.(node) + 1
        && reduced_cost network node edge = 0
      in
      let rec go pushed =
        let at = network.next_edge.(node) in
        if at = Dynarray.length ids then pushed
        else
          let id = Dynarray.get ids at in
          let edge = Dynarray.get network.edges id in
          let amount = if leads_on edge then push network edge.target sink (Int.min edge.residual (limit - pushed)) else 0 in
          if amount > 0 then (
            let reverse = Dynarray.get network.edges (id lxor 1) in
            edge.residual <- edge.residual - amount;
            reverse.residual <- reverse.residual + amount);
          if pushed + amount = limit then limit
          else (
            network.next_edge.(node) <- at + 1;
            go (pushed + amount))
      in
      go 0

  (** Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative. *)
  let min_cost_max_flow network source sink =
    let rec block_paths pushed =
      if assign_levels network source sink then (
        Array.fill network.next_edge 0 (Array.length network.next_edge) 0;
        block_paths (pushed + push network source sink max_int))
      else pushed
    in
    let rec go flow cost =
      if raise_potentials network source sink then
        let pushed = block_paths 0 in
        go (flow + pushed) (cost + (pushed * (network.potentials.(sink) - network.potentials.(source))))
      else (flow, cost)
    in
    go 0 0
end

let make_slots pool =
  let daypart_of hour = List.length (List.filter (fun start -> start <= hour) daypart_starts) - 1 in
  let slots_of screen =
    let impressions = Array.make (List.length daypart_starts) 0 in
    Array.iteri
      (fun h expected ->
        let daypart = daypart_of (h mod 24) in
        impressions.(daypart) <- impressions.(daypart) + expected)
      (Pool.hourly_impressions screen);
    List.mapi (fun daypart total -> { screen; daypart; capacity = total / block }) (Array.to_list impressions)
    |> List.filter (fun slot -> slot.capacity > 0)
  in
  List.concat_map slots_of (Array.to_list pool)

let draw_campaign rng id =
  let goal = 100 + Rng.below rng 900 in
  let countries = Table.create 16 in
  Array.iter (fun country -> if Rng.below rng 4 = 0 then Table.replace countries country ()) Pool.countries;
  let venue_penalties = Table.create 16 in
  Array.iter
    (fun venue ->
      let penalty = Rng.below rng 12 in
      if penalty < 8 then Table.replace venue_penalties venue penalty)
    Pool.venues;
  let dayparts = 1 + Rng.below rng 31 in
  let category = Rng.below rng 24 in
  { id; goal; countries; venue_penalties; dayparts; category }

(** The cost of a block of this slot, or [None] if the campaign does not target it. *)
let block_cost campaign { screen; daypart; _ } =
  if
    (campaign.dayparts lsr daypart) land 1 = 1
    && (screen.blocked_categories lsr campaign.category) land 1 = 0
    && Table.mem campaign.countries screen.country
  then
    Option.map (fun penalty -> 1 + (screen.floor_cents / 200) + penalty) (Table.find_opt campaign.venue_penalties screen.venue)
  else None

type offer = { slot : slot; cost : int; edge : int }

let biggest_first (a : row) (b : row) =
  match Int.compare b.blocks a.blocks with
  | 0 -> (
      match Int.compare a.slot.screen.id b.slot.screen.id with
      | 0 -> Int.compare a.slot.daypart b.slot.daypart
      | order -> order)
  | order -> order

let shortest_first a b =
  match Int.compare b.shortfall a.shortfall with 0 -> Int.compare a.campaign.id b.campaign.id | order -> order

let allocate campaigns slots free_blocks =
  let source = 0 in
  let sink = 1 in
  let first_campaign = 2 in
  let first_slot = first_campaign + List.length campaigns in
  let network = Network.create (first_slot + List.length slots) in
  let add_edge = Network.add_edge network in
  List.iteri (fun s free -> ignore (add_edge (first_slot + s) sink ~capacity:free ~cost:0)) free_blocks;
  let make_offers c campaign =
    let node = first_campaign + c in
    ignore (add_edge source node ~capacity:campaign.goal ~cost:0);
    let make_offer s slot =
      let offer cost = { slot; cost; edge = add_edge node (first_slot + s) ~capacity:campaign.goal ~cost } in
      Option.map offer (block_cost campaign slot)
    in
    List.filter_mapi make_offer slots
  in
  let offers = List.mapi make_offers campaigns in
  let blocks, cost = Network.min_cost_max_flow network source sink in
  let allocate_campaign campaign offers =
    let add allocation { slot; cost; edge } =
      match Network.flow_of network edge with
      | 0 -> allocation
      | blocks ->
          {
            allocation with
            delivered = allocation.delivered + blocks;
            shortfall = allocation.shortfall - blocks;
            cost = allocation.cost + (blocks * cost);
            rows = { slot; blocks } :: allocation.rows;
          }
    in
    let allocation = List.fold_left add { campaign; delivered = 0; shortfall = campaign.goal; cost = 0; rows = [] } offers in
    { allocation with rows = List.sort biggest_first allocation.rows }
  in
  (blocks, cost, List.sort shortest_first (List.map2 allocate_campaign campaigns offers))

let count_screens rows =
  let ids = Ids.create 64 in
  List.iter (fun (row : row) -> Ids.replace ids row.slot.screen.id ()) rows;
  Ids.length ids

let hash_allocation hash { campaign; delivered; shortfall; cost; rows } =
  List.iter (Hash.add hash) [ campaign.id; delivered; shortfall; count_screens rows ];
  Hash.add_float hash (if delivered = 0 then 0. else Float.of_int cost /. Float.of_int delivered);
  List.iter (fun { slot; blocks } -> List.iter (Hash.add hash) [ slot.screen.id; slot.daypart; blocks ]) rows

let () =
  let slots = make_slots (Pool.make 600 4) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let free_blocks = List.map (fun { capacity; _ } -> capacity - (capacity * Rng.below rng 60 / 100)) slots in
      let campaigns = List.init campaign_count (fun n -> draw_campaign rng (n + 1)) in
      let blocks, cost, allocations = allocate campaigns slots free_blocks in
      let hash = Hash.create () in
      Hash.add hash blocks;
      Hash.add hash cost;
      List.iter (hash_allocation hash) allocations;
      Hash.value hash)
