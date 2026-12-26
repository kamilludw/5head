(* What every suite project shares; see suite/CONTRACT.md. *)

let print_result checksum iterations_ms =
  let times = String.concat "," (List.map (Printf.sprintf "%.6f") iterations_ms) in
  Printf.printf "{\"checksum\":\"%08x\",\"iterationsMs\":[%s]}\n" checksum times

(** Times the iteration for as many rounds as the first argument says and prints the result as one JSON line. *)
let run iteration =
  let rounds = if Array.length Sys.argv > 1 then int_of_string Sys.argv.(1) else 10 in
  let checksum = Hash.create () in
  let iterations_ms =
    List.init rounds (fun i ->
        let start = Mtime_clock.now_ns () in
        let result = iteration i in
        let elapsed = Int64.sub (Mtime_clock.now_ns ()) start in
        Hash.add checksum result;
        Int64.to_float elapsed /. 1e6)
  in
  print_result (Hash.value checksum) iterations_ms
