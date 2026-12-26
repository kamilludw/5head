let generated = 20

let compile_and_run hash program args =
  let code = Compiler.compile program in
  let { Machine.result; steps } = Machine.execute code args in
  Array.iter (Hash.add hash) code;
  List.iter (Hash.add hash) [ Array.length code; result; steps ]

let () =
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      compile_and_run hash Programs.primes [ 1000 + Rng.below rng 25; 50 ];
      compile_and_run hash Programs.fib [ 20 + Rng.below rng 3 ];
      for _ = 1 to generated do
        let program = Programs.draw_program rng in
        compile_and_run hash program [ Rng.below rng 1_000_000 ]
      done;
      Hash.value hash)
