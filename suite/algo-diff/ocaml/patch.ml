open Myers

let context = 3

type kind = Keep | Drop | Add
type line = { kind : kind; text : string }

(** Lines are counted from 0. *)
type hunk = { old_start : int; old_count : int; new_start : int; new_count : int; lines : line Dynarray.t }

let make_hunk old_lines new_lines (first : change) changes =
  let before = Int.min first.old_start context in
  let old_start = first.old_start - before in
  let lines = Dynarray.create () in
  let add kind from start stop =
    for n = start to stop - 1 do
      Dynarray.add_last lines { kind; text = from.(n) }
    done
  in
  let at = ref old_start in
  let added = ref 0 in
  let dropped = ref 0 in
  List.iter
    (fun (change : change) ->
      add Keep old_lines !at change.old_start;
      add Drop old_lines change.old_start change.old_end;
      add Add new_lines change.new_start change.new_end;
      dropped := !dropped + change.old_end - change.old_start;
      added := !added + change.new_end - change.new_start;
      at := change.old_end)
    changes;
  add Keep old_lines !at (Int.min (Array.length old_lines) (!at + context));
  let count = Dynarray.length lines in
  { old_start; old_count = count - !added; new_start = first.new_start - before; new_count = count - !dropped; lines }

(** Splits off the changes that share a hunk with [last]. *)
let rec take_together (last : change) = function
  | (next : change) :: later when next.old_start - last.old_end <= 2 * context ->
      let together, rest = take_together next later in
      (next :: together, rest)
  | rest -> ([], rest)

let rec make_hunks old_lines new_lines = function
  | [] -> []
  | first :: later ->
      let together, rest = take_together first later in
      let hunk = make_hunk old_lines new_lines first (first :: together) in
      hunk :: make_hunks old_lines new_lines rest

let format hunks =
  let text = Buffer.create 65_536 in
  List.iter
    (fun { old_start; old_count; new_start; new_count; lines } ->
      Printf.bprintf text "@@ -%d,%d +%d,%d @@\n" (old_start + 1) old_count (new_start + 1) new_count;
      Dynarray.iter
        (fun line ->
          Buffer.add_char text (match line.kind with Keep -> ' ' | Drop -> '-' | Add -> '+');
          Buffer.add_string text line.text;
          Buffer.add_char text '\n')
        lines)
    hunks;
  Buffer.contents text

exception Does_not_fit of { line : int }

(** Returns the new lines. *)
let apply old_lines hunks =
  let result = Dynarray.create () in
  let at = ref 0 in
  let copy_until stop =
    for n = !at to stop - 1 do
      Dynarray.add_last result old_lines.(n)
    done;
    at := stop
  in
  let pass text =
    if !at >= Array.length old_lines || not (String.equal old_lines.(!at) text) then raise (Does_not_fit { line = !at + 1 });
    incr at
  in
  List.iter
    (fun hunk ->
      copy_until hunk.old_start;
      Dynarray.iter
        (fun { kind; text } ->
          match kind with
          | Keep ->
              pass text;
              Dynarray.add_last result text
          | Drop -> pass text
          | Add -> Dynarray.add_last result text)
        hunk.lines)
    hunks;
  copy_until (Array.length old_lines);
  Dynarray.to_list result
