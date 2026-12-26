module Table = Hashtbl.Make (String)

let blocks = [ "00-04"; "04-08"; "08-12"; "12-16"; "16-20"; "20-24" ]
let block_hours = 4
let combinations = 16

(** One screen in one block of hours. *)
type cell = { country : string; venue : string; size : string; block : string; floor_cents : int; impressions : int }

type sale = { cell : cell; sold : int; revenue_cents : int }

type group = {
  mutable cells : int;
  mutable impressions : int;
  mutable sold : int;
  mutable revenue_cents : int;
  mutable highest_floor : int;
}

type line = { key : string; group : group; fill : float; per_thousand : float; running_share : float }

let cells_of (screen : Pool.screen) =
  let totals = Array.make (List.length blocks) 0 in
  Array.iteri
    (fun hour impressions ->
      let block = hour mod 24 / block_hours in
      totals.(block) <- totals.(block) + impressions)
    (Pool.hourly_impressions screen);
  let size = Printf.sprintf "%dx%d" screen.width screen.height in
  List.mapi
    (fun n block ->
      {
        country = screen.country;
        venue = screen.venue;
        size;
        block;
        floor_cents = screen.floor_cents;
        impressions = totals.(n);
      })
    blocks
  |> List.filter (fun (cell : cell) -> cell.impressions > 0)

let sell rng cells =
  let max_floor = 800 + Rng.below rng 1200 in
  let busy = 20 + Rng.below rng 60 in
  let sell_cell cell =
    if cell.floor_cents > max_floor then None
    else
      let share = Int.min (busy + Rng.below rng 41) 100 in
      let sold = cell.impressions * share / 100 in
      Some { cell; sold; revenue_cents = sold * cell.floor_cents / 1000 }
  in
  List.filter_map sell_cell cells

(** The group the cell belongs to in the combination [mask]. *)
let key_of cell mask =
  let keep bit part = if mask land bit <> 0 then part else "*" in
  String.concat "|" [ keep 8 cell.country; keep 4 cell.venue; keep 2 cell.size; keep 1 cell.block ]

let group_of groups key =
  match Table.find_opt groups key with
  | Some group -> group
  | None ->
      let group = { cells = 0; impressions = 0; sold = 0; revenue_cents = 0; highest_floor = 0 } in
      Table.replace groups key group;
      group

(** One table of groups per combination. *)
let roll_up sales =
  let cube = Array.init combinations (fun _ -> Table.create 16) in
  let add { cell; sold; revenue_cents } =
    Array.iteri
      (fun mask groups ->
        let group = group_of groups (key_of cell mask) in
        group.cells <- group.cells + 1;
        group.impressions <- group.impressions + cell.impressions;
        group.sold <- group.sold + sold;
        group.revenue_cents <- group.revenue_cents + revenue_cents;
        group.highest_floor <- Int.max group.highest_floor cell.floor_cents)
      cube
  in
  List.iter add sales;
  cube

let highest_first (key_a, a) (key_b, b) =
  match Int.compare b.revenue_cents a.revenue_cents with 0 -> String.compare key_a key_b | order -> order

let ratio part whole = if whole = 0 then 0. else Float.of_int part /. Float.of_int whole

let report_groups groups =
  let total = Table.fold (fun _ group total -> total + group.revenue_cents) groups 0 in
  let add running (key, group) =
    let running = running + group.revenue_cents in
    let fill = ratio group.sold group.impressions in
    let per_thousand = ratio (group.revenue_cents * 1000) group.sold in
    (running, { key; group; fill; per_thousand; running_share = ratio running total })
  in
  snd (List.fold_left_map add 0 (List.sort highest_first (List.of_seq (Table.to_seq groups))))

let hash_line hash { key; group; fill; per_thousand; running_share } =
  Hash.add_string hash key;
  List.iter (Hash.add hash) [ group.cells; group.impressions; group.sold; group.revenue_cents; group.highest_floor ];
  List.iter (Hash.add_float hash) [ fill; per_thousand; running_share ]

let () =
  let cells = List.concat_map cells_of (Array.to_list (Pool.make 8000 9)) in
  Bench.run (fun i ->
      let cube = roll_up (sell (Rng.create i) cells) in
      let lines = List.concat_map report_groups (Array.to_list cube) in
      let hash = Hash.create () in
      Hash.add hash (List.length lines);
      List.iter (hash_line hash) lines;
      Hash.value hash)
