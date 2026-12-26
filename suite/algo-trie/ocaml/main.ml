let name_count = 100_000
let today_count = 2000
let suggestions = 1000
let lookups = 4000

let misspell rng text =
  let at = Rng.below rng (String.length text) in
  let kind = Rng.below rng 3 in
  let letter = if kind = 0 then "" else String.make 1 (Char.chr (Char.code 'a' + Rng.below rng 26)) in
  let kept = if kind = 2 then at else at + 1 in
  String.take_first at text ^ letter ^ String.drop_first kept text

let hash_names hash names =
  Hash.add hash (List.length names);
  List.iter (fun (name : Name.t) -> Hash.add hash name.id) names

let () =
  let setup_rng = Rng.create 1 in
  let names = Array.init name_count (Name.draw setup_rng) in
  let index = Trie.make names in
  Bench.run (fun i ->
      let rng = Rng.create (i + 2) in
      let hash = Hash.create () in
      let today = Array.init today_count (fun n -> Name.draw rng (name_count + n)) in
      let today_index = Trie.make today in
      let draw_text () =
        let from = if Rng.below rng 8 = 0 then today else names in
        from.(Rng.below rng (Array.length from)).text
      in
      let ask_both ask = List.sort Name.compare (List.rev_append (ask index) (ask today_index)) in
      for _ = 1 to suggestions do
        let text = draw_text () in
        let prefix = String.take_first (1 + Rng.below rng 6) text in
        hash_names hash (List.take Trie.limit (ask_both (fun trie -> Trie.suggest trie prefix)))
      done;
      for _ = 1 to lookups do
        let query = misspell rng (draw_text ()) in
        let query = if Rng.below rng 4 = 0 then misspell rng query else query in
        hash_names hash (ask_both (fun trie -> Trie.lookup trie query))
      done;
      Hash.value hash)
