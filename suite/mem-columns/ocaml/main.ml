let queries = 10

let hash_group hash ({ labels = a, b; rows; total; average } : Query.group) =
  Hash.add_string hash a;
  Hash.add_string hash b;
  Hash.add hash rows;
  Hash.add hash total;
  Hash.add_float hash average

let () =
  let plays = Plays.make () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to queries do
        let report = Query.run (Query.draw rng plays) in
        Hash.add hash report.selected;
        Hash.add hash report.groups;
        Dynarray.iter (hash_group hash) report.top
      done;
      Hash.value hash)
