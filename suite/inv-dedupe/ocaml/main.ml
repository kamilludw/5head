module Cells = Hashtbl.Make (Int)

let entries_per_iteration = 20_000
let min_lat = 36.
let min_lon = -10.
let cell_degrees = 0.0025
let columns = 16_000
let max_metres = 100.
let metres_per_degree = 111_195.
let radian = 0.017453292519943295

type entry = { id : int; name : string; lat : float; lon : float }

(* --- Names *)

(** Lower case, without accents; a space if it is neither letter nor digit. All letters of the feed are in Latin-1. *)
let fold point =
  if not (Uchar.is_char point) then ' '
  else
    match Uchar.to_char point with
    | ('a' .. 'z' | '0' .. '9') as c -> c
    | 'A' .. 'Z' as c -> Char.lowercase_ascii c
    (* á à ä å Á À Ä Å *)
    | '\xe1' | '\xe0' | '\xe4' | '\xe5' | '\xc1' | '\xc0' | '\xc4' | '\xc5' -> 'a'
    (* é è ë É È Ë *)
    | '\xe9' | '\xe8' | '\xeb' | '\xc9' | '\xc8' | '\xcb' -> 'e'
    (* ó ö ø Ó Ö Ø *)
    | '\xf3' | '\xf6' | '\xf8' | '\xd3' | '\xd6' | '\xd8' -> 'o'
    (* ú ü Ú Ü *)
    | '\xfa' | '\xfc' | '\xda' | '\xdc' -> 'u'
    | _ -> ' '

let fold_name name =
  let folded = Buffer.create (String.length name) in
  let rec go i =
    if i < String.length name then (
      let decoded = String.get_utf_8_uchar name i in
      Buffer.add_char folded (fold (Uchar.utf_decode_uchar decoded));
      go (i + Uchar.utf_decode_length decoded))
  in
  go 0;
  Buffer.contents folded

let is_noise = function "the" | "screen" | "digital" -> true | _ -> false

let spell_out = function
  | "st" | "str" -> "street"
  | "stn" -> "station"
  | "mkt" -> "market"
  | "brg" -> "bridge"
  | "cstl" -> "castle"
  | word -> word

let normalise name =
  String.split_on_char ' ' (fold_name name)
  |> List.filter (fun word -> not (String.is_empty word || is_noise word))
  |> List.map spell_out |> String.concat " "

let digit_of = function
  | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 1
  | '0' .. '9' as c -> Char.code c - Char.code '0' + 27
  | _ -> 0

(** Sorted, without repeats. *)
let trigrams_of name =
  let padded = " " ^ name ^ " " in
  let digit i = digit_of padded.[i] in
  let trigram i = (((digit i * 37) + digit (i + 1)) * 37) + digit (i + 2) in
  Array.of_list (List.sort_uniq Int.compare (List.init (String.length padded - 2) trigram))

(** Shared over all, of two sorted arrays. *)
let similarity (a : int array) (b : int array) =
  let rec count_shared i j shared =
    if i = Array.length a || j = Array.length b then shared
    else if a.(i) < b.(j) then count_shared (i + 1) j shared
    else if a.(i) > b.(j) then count_shared i (j + 1) shared
    else count_shared (i + 1) (j + 1) (shared + 1)
  in
  let shared = count_shared 0 0 0 in
  Float.of_int shared /. Float.of_int (Array.length a + Array.length b - shared)

(* --- Linking *)

(** Union-find: every member's parent. The root of a cluster is its earliest member. *)
module Clusters = struct
  let make size = Array.init size Fun.id

  let rec root_of parents member =
    let parent = parents.(member) in
    if parent = member then member
    else (
      parents.(member) <- parents.(parent);
      root_of parents parents.(member))

  let join parents a b =
    let root_a = root_of parents a in
    let root_b = root_of parents b in
    parents.(Int.max root_a root_b) <- Int.min root_a root_b
end

(** An entry made ready for comparison. *)
type listing = { entry : entry; normalised : string; trigrams : int array; cos_lat : float }

let listing_of entry =
  let normalised = normalise entry.name in
  { entry; normalised; trigrams = trigrams_of normalised; cos_lat = Maths.cos (entry.lat *. radian) }

let is_near later earlier =
  let dy = (later.entry.lat -. earlier.entry.lat) *. metres_per_degree in
  let dx = (later.entry.lon -. earlier.entry.lon) *. metres_per_degree *. later.cos_lat in
  let dx2 = dx *. dx in
  let dy2 = dy *. dy in
  dx2 +. dy2 <= max_metres *. max_metres

type links = { clusters : int array; mutable compared : int; mutable matched : int; mutable total_similarity : float }

let link listings threshold =
  let links = { clusters = Clusters.make (Array.length listings); compared = 0; matched = 0; total_similarity = 0. } in
  let compare_with n earlier =
    let listing = listings.(n) in
    let other = listings.(earlier) in
    if is_near listing other then (
      links.compared <- links.compared + 1;
      let score = similarity listing.trigrams other.trigrams in
      if score >= threshold then (
        links.matched <- links.matched + 1;
        links.total_similarity <- links.total_similarity +. score;
        Clusters.join links.clusters n earlier))
  in
  let cells = Cells.create 1024 in
  let add n { entry; _ } =
    let row = Float.to_int (Float.floor ((entry.lat -. min_lat) /. cell_degrees)) in
    let column = Float.to_int (Float.floor ((entry.lon -. min_lon) /. cell_degrees)) in
    for r = row - 1 to row + 1 do
      for c = column - 1 to column + 1 do
        Option.iter (Dynarray.iter (compare_with n)) (Cells.find_opt cells ((r * columns) + c))
      done
    done;
    let cell = (row * columns) + column in
    match Cells.find_opt cells cell with
    | Some members -> Dynarray.add_last members n
    | None -> Cells.replace cells cell (Dynarray.of_list [ n ])
  in
  Array.iteri add listings;
  links

let hash_clusters hash listings clusters =
  let sizes = Array.make (Array.length listings) 0 in
  let survivors = Array.copy listings in
  Array.iteri
    (fun n listing ->
      let root = Clusters.root_of clusters n in
      sizes.(root) <- sizes.(root) + 1;
      if String.length listing.normalised > String.length survivors.(root).normalised then survivors.(root) <- listing)
    listings;
  Array.iteri
    (fun root { entry; _ } ->
      if sizes.(root) >= 2 then (
        let survivor = survivors.(root) in
        List.iter (Hash.add hash) [ entry.id; sizes.(root); survivor.entry.id ];
        Hash.add_string hash survivor.normalised))
    listings

(* --- The feed *)

let short_forms =
  [| ("Street", "St."); ("Street", "Str"); ("Station", "Stn"); ("Market", "Mkt"); ("Bridge", "Brg"); ("Castle", "Cstl") |]

(** A letter, with its accent, and that in upper case. *)
let accents = [| ("a", "å", "Å"); ("o", "ø", "Ø"); ("e", "é", "É"); ("u", "ü", "Ü") |]

let uppercase name =
  Array.fold_left
    (fun name (_, small, capital) -> String.replace_all ~sub:small ~by:capital name)
    (String.uppercase_ascii name) accents

let lay_out (screen : Pool.screen) name = function
  | 0 -> Printf.sprintf "%s %s (%s)" screen.venue name screen.city
  | 1 -> Printf.sprintf "%s, %s - %s" name screen.city screen.venue
  | _ -> Printf.sprintf "The %s screen, %s, %s" screen.venue name screen.city

let characters_of name =
  let rec go i characters =
    if i = String.length name then List.rev characters
    else
      let length = Uchar.utf_decode_length (String.get_utf_8_uchar name i) in
      go (i + length) (String.sub name i length :: characters)
  in
  go 0 []

let draw_typo rng name =
  let characters = Array.of_list (characters_of name) in
  let typo = Rng.below rng 4 in
  let at = Rng.below rng (Array.length characters - 1) in
  (match typo with
  | 0 ->
      let character = characters.(at) in
      characters.(at) <- characters.(at + 1);
      characters.(at + 1) <- character
  | 1 -> characters.(at) <- ""
  | _ -> ());
  String.concat "" (Array.to_list characters)

let draw_messy_name rng (screen : Pool.screen) =
  let long, short = short_forms.(Rng.below rng (Array.length short_forms)) in
  let name = lay_out screen (String.replace_first ~sub:long ~by:short screen.name) (Rng.below rng 3) in
  let accent = Rng.below rng 8 in
  let name =
    if accent < Array.length accents then
      let plain, accented, _ = accents.(accent) in
      String.replace_all ~sub:plain ~by:accented name
    else name
  in
  let name =
    match Rng.below rng 4 with
    | 0 -> uppercase name
    (* The accented letters are small ones already. *)
    | 1 -> String.lowercase_ascii name
    | _ -> name
  in
  draw_typo rng name

let make_feed () =
  let rng = Rng.create 55 in
  let entries_of (screen : Pool.screen) =
    let draw_copy _ =
      let name = draw_messy_name rng screen in
      let north = (Rng.float rng -. 0.5) *. 0.0012 in
      let east = (Rng.float rng -. 0.5) *. 0.0012 in
      { id = 0; name; lat = screen.lat +. north; lon = screen.lon +. east }
    in
    let name = Printf.sprintf "%s, %s %s" screen.name screen.city screen.venue in
    let copies = if Rng.below rng 3 = 0 then 1 + Rng.below rng 3 else 0 in
    { id = 0; name; lat = screen.lat; lon = screen.lon } :: List.init copies draw_copy
  in
  let feed = Array.of_list (List.concat_map entries_of (Array.to_list (Pool.make 20_000 4))) in
  Array.shuffle ~rand:(Rng.below rng) feed;
  Array.mapi (fun n entry -> { entry with id = n + 1 }) feed

let () =
  let feed = make_feed () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let first = Rng.below rng (Array.length feed - entries_per_iteration) in
      let extra = Rng.float rng *. 0.25 in
      let listings = Array.map listing_of (Array.sub feed first entries_per_iteration) in
      let links = link listings (0.55 +. extra) in
      let hash = Hash.create () in
      Hash.add hash links.compared;
      Hash.add hash links.matched;
      Hash.add_float hash links.total_similarity;
      hash_clusters hash listings links.clusters;
      Hash.value hash)
