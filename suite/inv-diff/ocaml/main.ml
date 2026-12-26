module Table = Hashtbl.Make (String)

let nights = 8
let first_night = 20_000
let joining = 400

(* --- Fields *)

type 'a field = {
  position : int;
  get : Pool.screen -> 'a;
  set : Pool.screen -> 'a -> Pool.screen;
  equal : 'a -> 'a -> bool;
  hash : Hash.t -> 'a -> unit;
}

type any_field = Any : 'a field -> any_field
type change = Change : { field : 'a field; before : 'a; after : 'a } -> change

let text position get set = Any { position; get; set; equal = String.equal; hash = Hash.add_string }
let decimal position get set = Any { position; get; set; equal = Float.equal; hash = Hash.add_float }

let number position get set =
  Any { position; get; set; equal = Int.equal; hash = (fun hash n -> Hash.add_float hash (Float.of_int n)) }

let texts position get set =
  let hash hash texts =
    Hash.add hash (List.length texts);
    List.iter (Hash.add_string hash) texts
  in
  Any { position; get; set; equal = List.equal String.equal; hash }

let fields =
  [
    text 0 (fun s -> s.name) (fun s name -> { s with name });
    text 1 (fun s -> s.country) (fun s country -> { s with country });
    text 2 (fun s -> s.city) (fun s city -> { s with city });
    decimal 3 (fun s -> s.lat) (fun s lat -> { s with lat });
    decimal 4 (fun s -> s.lon) (fun s lon -> { s with lon });
    text 5 (fun s -> s.venue) (fun s venue -> { s with venue });
    number 6 (fun s -> s.width) (fun s width -> { s with width });
    number 7 (fun s -> s.height) (fun s height -> { s with height });
    number 8 (fun s -> s.floor_cents) (fun s floor_cents -> { s with floor_cents });
    number 9 (fun s -> s.weekly_impressions) (fun s weekly_impressions -> { s with weekly_impressions });
    number 10 (fun s -> s.open_hour) (fun s open_hour -> { s with open_hour });
    number 11 (fun s -> s.close_hour) (fun s close_hour -> { s with close_hour });
    number 12 (fun s -> s.blocked_categories) (fun s blocked_categories -> { s with blocked_categories });
    texts 13 (fun s -> s.tags) (fun s tags -> { s with tags });
  ]

(* --- Patches *)

type screen_change = { code : string; changes : change list }
type patch = { removed : string list; added : Pool.screen list; changed : screen_change list }

let changes_between older newer =
  let change (Any field) =
    let before = field.get older in
    let after = field.get newer in
    if field.equal before after then None else Some (Change { field; before; after })
  in
  List.filter_map change fields

let index key value items =
  let table = Table.create (List.length items) in
  List.iter (fun item -> Table.replace table (key item) (value item)) items;
  table

let index_by_code screens = index (fun (s : Pool.screen) -> s.code) Fun.id screens

let diff older newer =
  let before = index_by_code older in
  let after = index_by_code newer in
  let removed = List.filter_map (fun (s : Pool.screen) -> if Table.mem after s.code then None else Some s.code) older in
  let added = ref [] in
  let changed = ref [] in
  List.iter
    (fun (s : Pool.screen) ->
      match Table.find_opt before s.code with
      | None -> added := s :: !added
      | Some old -> (
          match changes_between old s with [] -> () | changes -> changed := { code = s.code; changes } :: !changed))
    newer;
  { removed; added = List.rev !added; changed = List.rev !changed }

let apply older patch =
  let removed = index Fun.id ignore patch.removed in
  let changed = index (fun change -> change.code) (fun change -> change.changes) patch.changed in
  let make_change s (Change { field; after; _ }) = field.set s after in
  let update (s : Pool.screen) =
    if Table.mem removed s.code then None
    else match Table.find_opt changed s.code with None -> Some s | Some changes -> Some (List.fold_left make_change s changes)
  in
  List.filter_map update older @ patch.added

let prove older newer patch =
  let result = apply older patch in
  match diff result newer with
  | { removed = []; added = []; changed = [] } when List.compare_lengths result newer = 0 -> ()
  | _ -> failwith "the patch does not lead to the new snapshot"

(* --- Snapshots *)

let edit rng (s : Pool.screen) =
  match Rng.below rng 9 with
  | 0 -> { s with floor_cents = 50 + Rng.below rng 1950 }
  | 1 -> { s with weekly_impressions = 500 + Rng.below rng 400_000 }
  | 2 -> { s with name = s.name ^ [| " A"; " B"; " C"; " D" |].(Rng.below rng 4) }
  | 3 ->
      let north = (Rng.float rng -. 0.5) *. 0.001 in
      let east = (Rng.float rng -. 0.5) *. 0.001 in
      { s with lat = s.lat +. north; lon = s.lon +. east }
  | 4 -> { s with venue = Pool.venues.(Rng.below rng 16) }
  | 5 -> { s with width = s.height; height = s.width }
  | 6 ->
      let open_hour = Rng.below rng 10 in
      let close_hour = 20 + Rng.below rng 5 in
      { s with open_hour; close_hour }
  | 7 -> (
      match s.tags with
      | _ :: (_ :: _ :: _ as tags) -> { s with tags }
      | tags -> { s with tags = tags @ [ Pool.tags.(Rng.below rng 32) ] })
  | _ -> { s with blocked_categories = s.blocked_categories lxor (1 lsl Rng.below rng 24) }

let rec edit_times n rng s = if n = 0 then s else edit_times (n - 1) rng (edit rng s)

let next_night pool night screens =
  let rng = Rng.create (100 + night) in
  let joined = Array.sub pool (first_night + (joining * (night - 1))) joining in
  let stayed = List.filter (fun _ -> Rng.below rng 50 <> 0) screens in
  let edited = List.map (fun s -> if Rng.below rng 20 = 0 then edit_times (1 + Rng.below rng 3) rng s else s) stayed in
  edited @ Array.to_list joined

let make_snapshot night =
  let pool = Pool.make (first_night + (joining * (nights - 1))) 4 in
  let first = Array.to_list (Array.sub pool 0 first_night) in
  let screens = Seq.fold_left (fun screens n -> next_night pool n screens) first (Seq.init night succ) in
  let shuffled = Array.of_list screens in
  Array.shuffle ~rand:(Rng.below (Rng.create (200 + night))) shuffled;
  Array.to_list shuffled

(* --- Hashing *)

let hash_change hash (Change { field; before; after }) =
  Hash.add hash field.position;
  field.hash hash before;
  field.hash hash after

let hash_patch { removed; added; changed } =
  let hash = Hash.create () in
  Hash.add hash (List.length removed);
  List.iter (Hash.add_string hash) removed;
  Hash.add hash (List.length added);
  List.iter (fun (s : Pool.screen) -> Hash.add_string hash s.code) added;
  Hash.add hash (List.length changed);
  List.iter
    (fun { code; changes } ->
      Hash.add_string hash code;
      List.iter (hash_change hash) changes)
    changed;
  Hash.value hash

let () =
  let snapshots = Array.init nights make_snapshot in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let night = Rng.below rng nights in
      let older = snapshots.(night) in
      let newer = snapshots.((night + 1 + Rng.below rng (nights - 1)) mod nights) in
      let patch = diff older newer in
      prove older newer patch;
      hash_patch patch)
