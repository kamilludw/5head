let epochs = 4
let bin_count = 10

(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)

let predict weights (rows : Rows.t) row =
  let score = ref 0. in
  for entry = rows.starts.(row) to rows.starts.(row + 1) - 1 do
    let part = weights.(rows.features.(entry)) *. rows.values.(entry) in
    score := !score +. part
  done;
  Rows.sigmoid !score

let learn weights (rows : Rows.t) row ~rate ~decay =
  let slope = predict weights rows row -. Bool.to_float rows.accepted.(row) in
  for entry = rows.starts.(row) to rows.starts.(row + 1) - 1 do
    let feature = rows.features.(entry) in
    let pull = slope *. rows.values.(entry) in
    let shrink = decay *. weights.(feature) in
    let change = rate *. (pull +. shrink) in
    weights.(feature) <- weights.(feature) -. change
  done

(** The mean log-loss of the held-out rows, and how many the model gets right. *)
let evaluate weights (rows : Rows.t) =
  let loss = ref 0. in
  let right = ref 0 in
  for row = Rows.training_count to Rows.count - 1 do
    let p = predict weights rows row in
    let accepted = rows.accepted.(row) in
    loss := !loss -. Maths.ln (Float.max 1e-15 (if accepted then p else 1. -. p));
    if Bool.equal (p >= 0.5) accepted then incr right
  done;
  (!loss /. Float.of_int (Rows.count - Rows.training_count), !right)

type bin = { mutable count : int; mutable accepted : int; mutable predicted : float }

let calibrate weights (rows : Rows.t) =
  let bins = Array.init bin_count (fun _ -> { count = 0; accepted = 0; predicted = 0. }) in
  for row = Rows.training_count to Rows.count - 1 do
    let p = predict weights rows row in
    let bin = bins.(Int.min (bin_count - 1) (Float.to_int (p *. Float.of_int bin_count))) in
    bin.count <- bin.count + 1;
    bin.accepted <- bin.accepted + Bool.to_int rows.accepted.(row);
    bin.predicted <- bin.predicted +. p
  done;
  bins

let () =
  let rows = Rows.make () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let extra_rate = Rng.float rng *. 0.15 in
      let start_rate = 0.05 +. extra_rate in
      let decay = Rng.float rng *. 0.001 in
      let weights = Array.make Rows.feature_count 0. in
      let order = Array.init Rows.training_count Fun.id in
      let hash = Hash.create () in
      for epoch = 0 to epochs - 1 do
        Array.shuffle ~rand:(Rng.below rng) order;
        Array.iteri
          (fun n row ->
            let step = (epoch * Rows.training_count) + n in
            let rate = start_rate /. (1. +. (Float.of_int step /. Float.of_int Rows.training_count)) in
            learn weights rows row ~rate ~decay)
          order;
        let log_loss, right = evaluate weights rows in
        Hash.add_float hash log_loss;
        Hash.add hash right
      done;
      Array.iter
        (fun bin ->
          Hash.add hash bin.count;
          Hash.add hash bin.accepted;
          Hash.add_float hash bin.predicted)
        (calibrate weights rows);
      Array.iter (Hash.add_float hash) weights;
      Hash.value hash)
