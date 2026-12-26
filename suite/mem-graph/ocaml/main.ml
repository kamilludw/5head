let node_count = 300_000
let rewires = 40_000
let replacements = 4000
let searches = 60
let search_limit = 1500
let walk_steps = 50_000

let () =
  let graph = Graph.make (Rng.create 1) node_count in
  Bench.run (fun i ->
      let rng = Rng.create (i + 10) in
      let hash = Hash.create () in
      for _ = 1 to rewires do
        Graph.rewire graph rng
      done;
      for _ = 1 to replacements do
        Graph.replace graph rng (Rng.below rng node_count)
      done;
      for _ = 1 to searches do
        let found = Graph.search graph (Graph.draw_from rng graph.nodes) search_limit in
        let hub, total = Graph.find_hub found in
        List.iter (Hash.add hash) [ Dynarray.length found; (Dynarray.get_last found).id; hub.id; total ]
      done;
      let node = ref (Graph.draw_from rng graph.nodes) in
      for _ = 1 to walk_steps do
        node :=
          (match Graph.draw_neighbour rng !node with
          | Some neighbour -> neighbour
          | None -> Graph.draw_from rng graph.nodes);
        Hash.add hash !node.id
      done;
      Hash.add hash graph.links;
      Hash.add hash graph.next_id;
      Hash.value hash)
