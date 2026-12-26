let key_range = 150_000
let loads = 90_000
let churns = 150_000
let scans = 750
let scan_width = 2000
let add_option hash value = Hash.add hash (Option.value value ~default:(-1))

let load tree rng hash =
  for n = 0 to loads - 1 do
    add_option hash (Btree.insert tree (Rng.below rng key_range) n)
  done

let churn tree rng hash =
  let inserts = ref loads in
  for _ = 1 to churns do
    let kind = Rng.below rng 4 in
    let key = Rng.below rng key_range in
    let value =
      match kind with
      | 0 ->
          let replaced = Btree.insert tree key !inserts in
          incr inserts;
          replaced
      | 1 -> Btree.get tree key
      | _ -> Btree.remove tree key
    in
    add_option hash value
  done

let scan_ranges tree rng hash =
  for _ = 1 to scans do
    let from = Rng.below rng key_range in
    let until = from + 1 + Rng.below rng scan_width in
    let count = ref 0 in
    let total = ref 0 in
    Btree.scan tree from until (fun _ value ->
        incr count;
        total := !total + value);
    Hash.add hash !count;
    Hash.add hash !total
  done

let thin_out tree hash =
  let keys = Dynarray.create () in
  Btree.scan tree 0 key_range (fun key _ -> Dynarray.add_last keys key);
  Dynarray.iteri (fun n key -> if n land 1 = 1 then add_option hash (Btree.remove tree key)) keys

let () =
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      let tree = Btree.create () in
      load tree rng hash;
      churn tree rng hash;
      scan_ranges tree rng hash;
      thin_out tree hash;
      Hash.add hash (Btree.height tree);
      Hash.add hash (Btree.count_nodes tree);
      Btree.scan tree 0 key_range (fun key value ->
          Hash.add hash key;
          Hash.add hash value);
      Hash.value hash)
