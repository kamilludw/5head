let degree = 16
let min_keys = degree - 1
let max_keys = (2 * degree) - 1

(** Child [n] holds what lies between keys [n - 1] and [n]; a leaf has none. *)
type node = { keys : int Dynarray.t; values : int Dynarray.t; children : node Dynarray.t }

type t = { mutable root : node }

let insert_at items at item =
  let length = Dynarray.length items in
  Dynarray.add_last items item;
  Dynarray.blit ~src:items ~src_pos:at ~dst:items ~dst_pos:(at + 1) ~len:(length - at);
  Dynarray.set items at item

let remove_at items at =
  let item = Dynarray.get items at in
  let after = at + 1 in
  Dynarray.blit ~src:items ~src_pos:after ~dst:items ~dst_pos:at ~len:(Dynarray.length items - after);
  Dynarray.remove_last items;
  item

(** Cuts off and returns what is at [at] and after it. *)
let split_off items at =
  let rest = Dynarray.init (Int.max 0 (Dynarray.length items - at)) (fun i -> Dynarray.get items (at + i)) in
  Dynarray.truncate items at;
  rest

let replace items at item =
  let old = Dynarray.get items at in
  Dynarray.set items at item;
  old

let empty_node () = { keys = Dynarray.create (); values = Dynarray.create (); children = Dynarray.create () }
let create () = { root = empty_node () }
let is_leaf node = Dynarray.is_empty node.children

(** The place of the first key that is not below [key]. *)
let lower_bound node key =
  let rec search low high =
    if low = high then low
    else
      let middle = (low + high) / 2 in
      if Dynarray.get node.keys middle < key then search (middle + 1) high else search low middle
  in
  search 0 (Dynarray.length node.keys)

let has_key node at key = at < Dynarray.length node.keys && Dynarray.get node.keys at = key

let rec get_in node key =
  let at = lower_bound node key in
  if has_key node at key then Some (Dynarray.get node.values at)
  else if is_leaf node then None
  else get_in (Dynarray.get node.children at) key

let split_if_overfull node at =
  let child = Dynarray.get node.children at in
  if Dynarray.length child.keys > max_keys then (
    let right =
      {
        keys = split_off child.keys (degree + 1);
        values = split_off child.values (degree + 1);
        children = split_off child.children (degree + 1);
      }
    in
    insert_at node.keys at (Dynarray.pop_last child.keys);
    insert_at node.values at (Dynarray.pop_last child.values);
    insert_at node.children (at + 1) right)

(** Returns the value replaced. May leave the node with one key too many. *)
let rec insert_in node key value =
  let at = lower_bound node key in
  if has_key node at key then Some (replace node.values at value)
  else if is_leaf node then (
    insert_at node.keys at key;
    insert_at node.values at value;
    None)
  else
    let replaced = insert_in (Dynarray.get node.children at) key value in
    split_if_overfull node at;
    replaced

(** The last entry of the child left of key [at] goes up, and that key down to the right. *)
let move_right node at =
  let left = Dynarray.get node.children at in
  let right = Dynarray.get node.children (at + 1) in
  insert_at right.keys 0 (replace node.keys at (Dynarray.pop_last left.keys));
  insert_at right.values 0 (replace node.values at (Dynarray.pop_last left.values));
  if not (is_leaf left) then insert_at right.children 0 (Dynarray.pop_last left.children)

(** The first entry of the child right of key [at] goes up, and that key down to the left. *)
let move_left node at =
  let left = Dynarray.get node.children at in
  let right = Dynarray.get node.children (at + 1) in
  Dynarray.add_last left.keys (replace node.keys at (remove_at right.keys 0));
  Dynarray.add_last left.values (replace node.values at (remove_at right.values 0));
  if not (is_leaf right) then Dynarray.add_last left.children (remove_at right.children 0)

(** Merges the children on either side of key [at] around it. *)
let merge_around node at =
  let left = Dynarray.get node.children at in
  let right = remove_at node.children (at + 1) in
  Dynarray.add_last left.keys (remove_at node.keys at);
  Dynarray.append left.keys right.keys;
  Dynarray.add_last left.values (remove_at node.values at);
  Dynarray.append left.values right.values;
  Dynarray.append left.children right.children

(** Gives the child at [at] a key from a sibling, or merges the two, if it has too few. *)
let top_up node at =
  let key_count n = Dynarray.length (Dynarray.get node.children n).keys in
  if key_count at < min_keys then
    if at > 0 && key_count (at - 1) > min_keys then move_right node (at - 1)
    else if at < Dynarray.length node.keys && key_count (at + 1) > min_keys then move_left node at
    else merge_around node (Int.max 0 (at - 1))

let rec remove_last node =
  if is_leaf node then
    let key = Dynarray.pop_last node.keys in
    (key, Dynarray.pop_last node.values)
  else
    let at = Dynarray.length node.children - 1 in
    let last = remove_last (Dynarray.get node.children at) in
    top_up node at;
    last

(** Returns the value removed. May leave the node with one key too few. *)
let rec remove_in node key =
  let at = lower_bound node key in
  let is_found = has_key node at key in
  if is_leaf node then
    if is_found then (
      ignore (remove_at node.keys at);
      Some (remove_at node.values at))
    else None
  else
    let child = Dynarray.get node.children at in
    let removed =
      if is_found then (
        let last_key, last_value = remove_last child in
        Dynarray.set node.keys at last_key;
        Some (replace node.values at last_value))
      else remove_in child key
    in
    top_up node at;
    removed

let get tree key = get_in tree.root key

(** Returns the value replaced. *)
let insert tree key value =
  let replaced = insert_in tree.root key value in
  if Dynarray.length tree.root.keys > max_keys then (
    let root = empty_node () in
    Dynarray.add_last root.children tree.root;
    split_if_overfull root 0;
    tree.root <- root);
  replaced

(** Returns the value removed. *)
let remove tree key =
  let removed = remove_in tree.root key in
  if Dynarray.is_empty tree.root.keys && not (is_leaf tree.root) then tree.root <- Dynarray.get tree.root.children 0;
  removed

(** Visits the entries with [from <= key < until] in ascending order. *)
let scan tree from until visit =
  let rec scan_node node =
    let rec scan_from at =
      if not (is_leaf node) then scan_node (Dynarray.get node.children at);
      if at < Dynarray.length node.keys && Dynarray.get node.keys at < until then (
        visit (Dynarray.get node.keys at) (Dynarray.get node.values at);
        scan_from (at + 1))
    in
    scan_from (lower_bound node from)
  in
  scan_node tree.root

let height tree =
  let rec height_of node = if is_leaf node then 1 else 1 + height_of (Dynarray.get node.children 0) in
  height_of tree.root

let count_nodes tree =
  let rec count_in node = Dynarray.fold_left (fun count child -> count + count_in child) 1 node.children in
  count_in tree.root
