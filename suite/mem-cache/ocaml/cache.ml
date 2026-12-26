(* A cache that drops what was used least recently. *)

module Int_table = Hashtbl.Make (Int)

(** All entries form a list in the order of their last use. *)
type 'a entry =
  | Nil
  | Entry of { key : int; mutable value : 'a; mutable expires_at : int; mutable newer : 'a entry; mutable older : 'a entry }

type 'a t = {
  capacity : int;
  entries : 'a entry Int_table.t;
  mutable newest : 'a entry;
  mutable oldest : 'a entry;
  mutable hits : int;
  mutable misses : int;
  mutable expired : int;
  mutable evicted : int;
}

let create capacity =
  { capacity; entries = Int_table.create capacity; newest = Nil; oldest = Nil; hits = 0; misses = 0; expired = 0; evicted = 0 }

let length cache = Int_table.length cache.entries

(** Joins the neighbours of an entry that goes. *)
let unlink cache ~newer ~older =
  (match newer with Nil -> cache.newest <- older | Entry entry -> entry.older <- older);
  match older with Nil -> cache.oldest <- newer | Entry entry -> entry.newer <- newer

let link_newest cache = function
  | Nil -> ()
  | Entry entry as linked ->
      entry.newer <- Nil;
      entry.older <- cache.newest;
      (match cache.newest with Nil -> cache.oldest <- linked | Entry newest -> newest.newer <- linked);
      cache.newest <- linked

let remove cache = function
  | Nil -> ()
  | Entry { key; newer; older; _ } ->
      Int_table.remove cache.entries key;
      unlink cache ~newer ~older

let get cache key ~now =
  match Int_table.find_opt cache.entries key with
  | None | Some Nil ->
      cache.misses <- cache.misses + 1;
      None
  | Some (Entry { expires_at; _ } as entry) when expires_at <= now ->
      remove cache entry;
      cache.expired <- cache.expired + 1;
      cache.misses <- cache.misses + 1;
      None
  | Some (Entry { value; newer; older; _ } as entry) ->
      cache.hits <- cache.hits + 1;
      unlink cache ~newer ~older;
      link_newest cache entry;
      Some value

let put cache key value ~expires_at =
  match Int_table.find_opt cache.entries key with
  | Some (Entry entry as linked) ->
      entry.value <- value;
      entry.expires_at <- expires_at;
      unlink cache ~newer:entry.newer ~older:entry.older;
      link_newest cache linked
  | None | Some Nil ->
      let entry = Entry { key; value; expires_at; newer = Nil; older = Nil } in
      Int_table.add cache.entries key entry;
      link_newest cache entry;
      if length cache > cache.capacity then begin
        remove cache cache.oldest;
        cache.evicted <- cache.evicted + 1
      end

let delete cache key = Option.iter (remove cache) (Int_table.find_opt cache.entries key)

(** Removes what has expired among the [limit] oldest entries. *)
let sweep cache ~now ~limit =
  let rec go entry left =
    match entry with
    | Entry { expires_at; newer; _ } when left > 0 ->
        if expires_at <= now then begin
          remove cache entry;
          cache.expired <- cache.expired + 1
        end;
        go newer (left - 1)
    | _ -> ()
  in
  go cache.oldest limit

let newest_keys cache limit =
  let rec go entry left = match entry with Entry { key; older; _ } when left > 0 -> key :: go older (left - 1) | _ -> [] in
  go cache.newest limit
