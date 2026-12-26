module Task = Domainslib.Task
module Table = Hashtbl.Make (String)

let record_count = 240_000
let threads = 4
let block_size = 40_000

type play_record = {
  id : int;
  screen : string;
  campaign : string;
  price_cents : int;
  impressions : int;
  played_at : int;
}

type totals = { mutable plays : int; mutable delivered : int; mutable revenue_cents : int }
type sorted_block = { records : play_record array; campaigns : totals Table.t }

let draw_record rng n =
  let screen = Printf.sprintf "SCR-%06d" (Rng.below rng 20_000) in
  let u = Rng.float rng in
  let campaign = Printf.sprintf "cmp-%03d" (Float.to_int (u *. u *. 500.)) in
  let price_cents = 50 + Rng.below rng 2000 in
  let impressions = 1 + Rng.below rng 400 in
  let played_at = 1_790_000_000 + Rng.below rng 604_800 in
  { id = n + 1; screen; campaign; price_cents; impressions; played_at }

let compare_records a b =
  match Int.compare b.price_cents a.price_cents with
  | 0 -> ( match Int.compare a.played_at b.played_at with 0 -> Int.compare a.id b.id | order -> order)
  | order -> order

let add_totals campaigns name ~plays ~delivered ~revenue_cents =
  match Table.find_opt campaigns name with
  | Some totals ->
      totals.plays <- totals.plays + plays;
      totals.delivered <- totals.delivered + delivered;
      totals.revenue_cents <- totals.revenue_cents + revenue_cents
  | None -> Table.add campaigns name { plays; delivered; revenue_cents }

(** Sorts [records] in place. *)
let sort_block records =
  Array.fast_sort compare_records records;
  let campaigns = Table.create 512 in
  Array.iter
    (fun { campaign; impressions; price_cents; _ } ->
      add_totals campaigns campaign ~plays:1 ~delivered:impressions ~revenue_cents:price_cents)
    records;
  { records; campaigns }

(** Takes the first of the heads of all blocks each time. *)
let merge blocks =
  let taken = Array.map (fun _ -> 0) blocks in
  let is_empty b = taken.(b) = Array.length blocks.(b) in
  let head b = blocks.(b).(taken.(b)) in
  let rec find_first best b =
    if b = Array.length blocks then best
    else if (not (is_empty b)) && (is_empty best || compare_records (head b) (head best) < 0) then find_first b (b + 1)
    else find_first best (b + 1)
  in
  let length = Array.fold_left (fun sum block -> sum + Array.length block) 0 blocks in
  Array.init length (fun _ ->
      let from = find_first 0 1 in
      let record = head from in
      taken.(from) <- taken.(from) + 1;
      record)

let () =
  let records = Array.init record_count (draw_record (Rng.create 1)) in
  (* The main domain is the fourth. *)
  let pool = Task.setup_pool ~num_domains:(threads - 1) () in
  let sort_blocks start =
    let sort_part t = sort_block (Array.sub records (start + (t * block_size)) block_size) in
    Task.run pool (fun () ->
        let parts = List.init threads (fun t -> Task.async pool (fun () -> sort_part t)) in
        List.map (Task.await pool) parts)
  in
  Bench.run (fun i ->
      let blocks = sort_blocks (Rng.below (Rng.create i) (record_count - (threads * block_size) + 1)) in
      let merged = merge (Array.of_list (List.map (fun block -> block.records) blocks)) in
      let campaigns = Table.create 512 in
      List.iter
        (fun block ->
          Table.iter
            (fun name { plays; delivered; revenue_cents } -> add_totals campaigns name ~plays ~delivered ~revenue_cents)
            block.campaigns)
        blocks;

      let hash = Hash.create () in
      Array.iter (fun record -> Hash.add hash record.id) merged;
      for n = 0 to 999 do
        Hash.add_string hash merged.(n).screen;
        Hash.add_string hash merged.(n).campaign
      done;
      Table.to_seq campaigns |> List.of_seq
      |> List.sort (fun (a, _) (b, _) -> String.compare a b)
      |> List.iter (fun (name, totals) ->
             Hash.add_string hash name;
             List.iter (Hash.add hash) [ totals.plays; totals.delivered; totals.revenue_cents ]);
      Hash.value hash);
  Task.teardown_pool pool
