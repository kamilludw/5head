module Letters = Hashtbl.Make (Char)

let limit = 10

type t = {
  children : t Letters.t;
  mutable name : Name.t option;  (** The name that ends here. *)
  mutable best : Name.t;  (** The best name here or below. *)
}

let make_node best = { children = Letters.create 1; name = None; best }

let insert trie (name : Name.t) =
  let improve node = node.best <- Name.better_of node.best name in
  let descend node letter =
    match Letters.find_opt node.children letter with
    | Some child ->
        improve child;
        child
    | None ->
        let child = make_node name in
        Letters.add node.children letter child;
        child
  in
  improve trie;
  let last = String.fold_left descend trie name.text in
  last.name <- Some (match last.name with Some known -> Name.better_of known name | None -> name)

(** Of at least one name. *)
let make names =
  let trie = make_node names.(0) in
  Array.iter (insert trie) names;
  trie

(** Follows the letters of [text] from [at] on. *)
let rec walk node text at =
  if at = String.length text then Some node
  else match Letters.find_opt node.children text.[at] with Some child -> walk child text (at + 1) | None -> None

(** The best names that start with [prefix]. *)
let suggest trie prefix =
  let heap = Best_first.create () in
  let push_node node = Best_first.push heap { best = node.best; group = Some node } in
  let rec take count =
    if count = 0 then []
    else
      match Best_first.pop heap with
      | None -> []
      | Some { best; group = None } -> best :: take (count - 1)
      | Some { group = Some node; _ } ->
          Option.iter (fun name -> Best_first.push heap { best = name; group = None }) node.name;
          Letters.iter (fun _ child -> push_node child) node.children;
          take count
  in
  Option.iter push_node (walk trie prefix 0);
  take limit

(** The names within one edit of [query], in no particular order. *)
let lookup trie query =
  let names = ref [] in
  let add node =
    match node.name with
    | Some name when not (List.exists (fun (known : Name.t) -> known.id = name.id) !names) -> names := name :: !names
    | Some _ | None -> ()
  in
  let add_after node at = Option.iter add (walk node query at) in
  let rec edit_from node at =
    if at = String.length query then (
      add node;
      Letters.iter (fun _ child -> add child) node.children)
    else (
      add_after node (at + 1);
      Letters.iter
        (fun letter child ->
          add_after child at;
          if letter <> query.[at] then add_after child (at + 1))
        node.children;
      Option.iter (fun next -> edit_from next (at + 1)) (Letters.find_opt node.children query.[at]))
  in
  edit_from trie 0;
  !names
