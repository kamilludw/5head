let depots = 3
let destinations = 50
let pairs = 24

let hash_path hash path =
  Hash.add hash (List.length path);
  List.iter (Hash.add hash) path

let () =
  let network = Network.make () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to depots do
        let tree = Network.dijkstra network (Rng.below rng Network.junctions) in
        Array.iter (Hash.add hash) tree.best;
        for _ = 1 to destinations do
          hash_path hash (Network.path_to tree (Rng.below rng Network.junctions))
        done
      done;
      for _ = 1 to pairs do
        let source = Rng.below rng Network.junctions in
        let target = Rng.below rng Network.junctions in
        let route = Network.a_star network source target in
        Hash.add hash route.total;
        Hash.add hash route.settled;
        hash_path hash route.path
      done;
      Hash.value hash)
