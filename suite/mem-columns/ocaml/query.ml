open Plays

let top_count = 10
let min_group_rows = 5

type filter =
  | Range of { column : int array; min : int; max : int }
  | One_of of { column : text_column; values : string list }
  | Contains of { column : text_column; text : string }

type ranking = Total | Average | Rows

type t = { filters : filter list; group_by : text_column * text_column; measure : int array; ranking : ranking }
type group = { labels : string * string; rows : int; total : int; average : float }
type report = { selected : int; groups : int; top : group Dynarray.t }

(* --- Drawing one *)

let draw_text_filter rng plays =
  if Rng.below rng 2 = 0 then
    let count = 3 + Rng.below rng 4 in
    One_of { column = plays.country; values = List.init count (fun _ -> Pool.countries.(Rng.below rng 12)) }
  else
    let words = Array.append seasons products in
    Contains { column = plays.campaign; text = words.(Rng.below rng 16) }

let draw rng (plays : Plays.t) =
  let hour = Rng.below rng 16 in
  let hours = Range { column = plays.hour; min = hour; max = hour + 4 + Rng.below rng 8 } in
  let day = Rng.below rng 60 in
  let days = Range { column = plays.day; min = day; max = day + 14 + Rng.below rng 28 } in
  let texts = draw_text_filter rng plays in
  let filters =
    match Rng.below rng 3 with 0 -> [ hours; days; texts ] | 1 -> [ days; texts; hours ] | _ -> [ texts; hours; days ]
  in
  let columns = [| plays.country; plays.city; plays.venue; plays.format; plays.campaign; plays.advertiser |] in
  let a = Rng.below rng 6 in
  let b = (a + 1 + Rng.below rng 5) mod 6 in
  let measure = [| plays.cents; plays.impressions; plays.seconds |].(Rng.below rng 3) in
  let ranking = [| Total; Average; Rows |].(Rng.below rng 3) in
  { filters; group_by = (columns.(a), columns.(b)); measure; ranking }

(* --- Running it *)

(** The first [size] rows are selected. *)
type selection = { rows : int array; mutable size : int }

(** Keeps the rows that match. *)
let narrow selection is_match =
  let kept = ref 0 in
  for n = 0 to selection.size - 1 do
    let row = selection.rows.(n) in
    if is_match row then begin
      selection.rows.(!kept) <- row;
      incr kept
    end
  done;
  selection.size <- !kept

(** Tests every value of the dictionary once. *)
let narrow_text selection column is_match =
  let matches = Array.map is_match column.values in
  narrow selection (fun row -> matches.(column.codes.(row)))

let apply selection = function
  | Range { column; min; max } -> narrow selection (fun row -> column.(row) >= min && column.(row) <= max)
  | One_of { column; values } -> narrow_text selection column (fun value -> List.exists (String.equal value) values)
  | Contains { column; text } -> narrow_text selection column (String.includes ~affix:text)

let rank_value ranking group =
  match ranking with Total -> Float.of_int group.total | Average -> group.average | Rows -> Float.of_int group.rows

(** Keeps [top] sorted, highest value first, and at most [top_count] long. *)
let insert_ranked ranking top group =
  let value = rank_value ranking group in
  let rec find_place at = if at > 0 && rank_value ranking (Dynarray.get top (at - 1)) < value then find_place (at - 1) else at in
  let size = Dynarray.length top in
  let at = find_place size in
  if at < top_count then begin
    Dynarray.add_last top group;
    Dynarray.blit ~src:top ~src_pos:at ~dst:top ~dst_pos:(at + 1) ~len:(size - at);
    Dynarray.set top at group;
    Dynarray.truncate top top_count
  end

let run { filters; group_by = a, b; measure; ranking } =
  let selection = { rows = Array.init row_count Fun.id; size = row_count } in
  List.iter (apply selection) filters;

  let size_b = Array.length b.values in
  let rows = Array.make (Array.length a.values * size_b) 0 in
  let totals = Array.make (Array.length rows) 0 in
  for n = 0 to selection.size - 1 do
    let row = selection.rows.(n) in
    let group = (a.codes.(row) * size_b) + b.codes.(row) in
    rows.(group) <- rows.(group) + 1;
    totals.(group) <- totals.(group) + measure.(row)
  done;

  let groups = ref 0 in
  let top = Dynarray.create () in
  Array.iteri
    (fun group rows ->
      if rows > 0 then incr groups;
      if rows >= min_group_rows then
        let total = totals.(group) in
        let labels = (a.values.(group / size_b), b.values.(group mod size_b)) in
        insert_ranked ranking top { labels; rows; total; average = Float.of_int total /. Float.of_int rows })
    rows;
  { selected = selection.size; groups = !groups; top }
