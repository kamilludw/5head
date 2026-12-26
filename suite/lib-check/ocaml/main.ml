let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to 20_000 do
        let x = (Rng.float rng -. 0.5) *. 40. in
        List.iter (Hash.add_float hash) [ Maths.sin x; Maths.cos x; Maths.exp x; Maths.ln (Float.abs x +. 1e-9) ]
      done;
      let count = Rng.below rng 1000 in
      Hash.add_bytes hash (Bytes.init count (fun _ -> Char.chr (Rng.below rng 256)));
      Array.iter
        (fun screen ->
          Pool.hash_screen hash screen;
          Array.iter (Hash.add hash) (Pool.hourly_impressions screen))
        (Pool.make 2000 i);
      Hash.value hash)
