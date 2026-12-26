module Table = Hashtbl.Make (String)

let document_count = 8
let line_count = 3000

let words =
  [| "screen"; "loop"; "slot"; "region"; "street"; "floor"; "price"; "window"; "hour"; "day"; "list"; "map"; "when"; "then";
     "else"; "return"; "set"; "get"; "from"; "to"; "count"; "limit"; "first"; "last" |]

let draw_line rng =
  let indent = String.make (2 * Rng.below rng 4) ' ' in
  match Rng.below rng 10 with
  | 0 -> ""
  | 1 -> indent ^ "}"
  | _ ->
      let count = 2 + Rng.below rng 6 in
      indent ^ String.concat " " (List.init count (fun _ -> words.(Rng.below rng (Array.length words))))

let draw_lines rng count = List.init count (fun _ -> draw_line rng)
let make_document seed = String.concat "\n" (draw_lines (Rng.create seed) line_count)

let revise rng text =
  let rec go revised = function
    | [] -> List.rev revised
    | line :: later -> (
        match Rng.below rng 100 with
        | 0 | 1 | 2 -> go revised later
        | 3 | 4 | 5 -> go (draw_line rng :: revised) later
        | 6 | 7 | 8 -> go (line :: draw_line rng :: revised) later
        | 9 -> go revised (List.drop (Rng.below rng 20) later)
        | 10 ->
            let fresh = draw_lines rng (1 + Rng.below rng 20) in
            go (line :: List.rev_append fresh revised) later
        | _ -> go (line :: revised) later)
  in
  String.concat "\n" (go [] (String.split_on_char '\n' text))

let split_lines text = Array.of_list (String.split_on_char '\n' text)

(** Equal lines get equal numbers. *)
let number_lines numbers lines =
  Array.map
    (fun line ->
      match Table.find_opt numbers line with
      | Some number -> number
      | None ->
          let number = Table.length numbers in
          Table.add numbers line number;
          number)
    lines

let () =
  let documents = List.init document_count (fun n -> make_document (n + 1)) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      List.iter
        (fun text ->
          let revised = revise rng text in
          let old_lines = split_lines text in
          let new_lines = split_lines revised in
          let numbers = Table.create 4096 in
          let old_numbers = number_lines numbers old_lines in
          let new_numbers = number_lines numbers new_lines in
          let rounds = Myers.find_rounds old_numbers new_numbers in
          let changes = Myers.find_changes rounds (Array.length old_lines) (Array.length new_lines) in
          let hunks = Patch.make_hunks old_lines new_lines changes in
          let patch = Patch.format hunks in
          let patched = String.concat "\n" (Patch.apply old_lines hunks) in
          if not (String.equal patched revised) then failwith "the patch does not lead to the new version";

          Hash.add hash (List.length rounds);
          List.iter
            (fun ({ old_start; old_count; new_start; new_count; _ } : Patch.hunk) ->
              List.iter (Hash.add hash) [ old_start; old_count; new_start; new_count ])
            hunks;
          Hash.add hash (String.length patch);
          if i mod 8 = 7 then Hash.add_bytes hash (Bytes.of_string patch))
        documents;
      Hash.value hash)
