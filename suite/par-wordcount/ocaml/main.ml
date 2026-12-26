module Task = Domainslib.Task
module Table = Hashtbl.Make (String)

let text_bytes = 20_000_000
let threads = 4
let part_bytes = 4_000_000
let top = 1000
let is_letter = function 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false

(** The first place from [at] on that is not inside a word. *)
let rec find_end text at = if at < String.length text && is_letter text.[at] then find_end text (at + 1) else at

let add_count counts word more =
  match Table.find_opt counts word with Some count -> count := !count + more | None -> Table.add counts word (ref more)

let count_words part =
  let text = String.lowercase_ascii part in
  let counts = Table.create 1024 in
  let rec count_from at =
    if at < String.length text then (
      let stop = find_end text at in
      if stop > at then add_count counts (String.sub text at (stop - at)) 1;
      count_from (stop + 1))
  in
  count_from 0;
  counts

(** The highest count first, then by word. *)
let compare_entries (a, m) (b, n) = match Int.compare n m with 0 -> String.compare a b | order -> order

let () =
  let text = Corpus.make (Rng.create 1) text_bytes in
  (* The main domain is the fourth. *)
  let pool = Task.setup_pool ~num_domains:(threads - 1) () in
  let count_parts start =
    let cut t = find_end text (start + (t * part_bytes)) in
    let count_part t = count_words (String.sub text (cut t) (cut (t + 1) - cut t)) in
    Task.run pool (fun () ->
        let parts = List.init threads (fun t -> Task.async pool (fun () -> count_part t)) in
        List.map (Task.await pool) parts)
  in
  Bench.run (fun i ->
      let parts = count_parts (Rng.below (Rng.create i) (text_bytes - (threads * part_bytes) + 1)) in
      let totals = Table.create 1024 in
      List.iter (Table.iter (fun word count -> add_count totals word !count)) parts;
      let entries = Table.fold (fun word count entries -> (word, !count) :: entries) totals [] in
      let ranked = List.sort compare_entries entries in
      let hash = Hash.create () in
      Hash.add hash (List.fold_left (fun sum (_, count) -> sum + count) 0 entries);
      Hash.add hash (List.length entries);
      List.iter
        (fun (word, count) ->
          Hash.add_string hash word;
          Hash.add hash count)
        (List.take top ranked);
      Hash.value hash);
  Task.teardown_pool pool
