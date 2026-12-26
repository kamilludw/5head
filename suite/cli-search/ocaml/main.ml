type word = {
  text : string;
  count_in : string -> int;  (** how often the word stands alone in a line *)
  mutable times : int;
  mutable files : int;
}

type search = { words : word list; found : Buffer.t; mutable lines : int; mutable files : int; mutable binary : int }

let is_word_char = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false

(** Prepares the search for [text] once, for all lines. *)
let make_word text =
  let find_all = String.find_all ~sub:text in
  let count_in line =
    let add start count =
      let stop = start + String.length text in
      let goes_on = (start > 0 && is_word_char line.[start - 1]) || (stop < String.length line && is_word_char line.[stop]) in
      if goes_on then count else count + 1
    in
    find_all add line 0
  in
  { text; count_in; times = 0; files = 0 }

(** The paths below [directory], with [/] between names, in no particular order. *)
let rec list_files directory prefix =
  let visit name =
    let path = Filename.concat directory name in
    if String.starts_with ~prefix:"." name then []
    else
      match (Unix.lstat path).st_kind with
      | S_DIR -> list_files path (prefix ^ name ^ "/")
      | S_REG -> [ prefix ^ name ]
      | _ -> []
  in
  List.concat_map visit (Array.to_list (Sys.readdir directory))

let add_line search path in_file n line =
  let is_found = ref false in
  List.iteri
    (fun w word ->
      let times = word.count_in line in
      in_file.(w) <- in_file.(w) + times;
      if times > 0 then is_found := true)
    search.words;
  if !is_found then begin
    search.lines <- search.lines + 1;
    Printf.bprintf search.found "%s:%d: %s\n" path (n + 1) line
  end

let add_file search path content =
  if String.contains content '\000' then search.binary <- search.binary + 1
  else if not (String.is_valid_utf_8 content) then failwith (path ^ " is not UTF-8")
  else begin
    search.files <- search.files + 1;
    let in_file = Array.make (List.length search.words) 0 in
    List.iteri (add_line search path in_file) (String.split_on_char '\n' content);
    List.iteri
      (fun w word ->
        if in_file.(w) > 0 then begin
          word.times <- word.times + in_file.(w);
          word.files <- word.files + 1
        end)
      search.words
  end

let print_report search =
  Buffer.output_buffer stdout search.found;
  print_newline ();
  List.iter (fun word -> Printf.printf "%-10s %6d times in %d files\n" word.text word.times word.files) search.words;
  Printf.printf "%d files searched, %d binary, %d lines found\n" search.files search.binary search.lines

let search_tree root =
  let words = [ "battery"; "error"; "offline"; "overheated"; "reboot"; "retry"; "signature"; "timeout" ] in
  let search = { words = List.map make_word words; found = Buffer.create 65_536; lines = 0; files = 0; binary = 0 } in
  list_files root "" |> List.sort String.compare
  |> List.iter (fun path ->
         add_file search path (In_channel.with_open_bin (Filename.concat root path) In_channel.input_all));
  search

let fail message =
  prerr_endline message;
  exit 1

let () =
  if Array.length Sys.argv < 2 then fail "usage: cli-search <directory>";
  match search_tree Sys.argv.(1) with
  | search -> print_report search
  | exception (Sys_error message | Failure message) -> fail message
  | exception Unix.Unix_error (error, _, path) -> fail (Printf.sprintf "%s: %s" path (Unix.error_message error))
