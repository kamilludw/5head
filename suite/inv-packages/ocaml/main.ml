module Table = Hashtbl.Make (String)

let segments_per_city = 20
let segment_count = Pool.city_count * segments_per_city

(** What a package can be built from: a screen, its weekly price and the segments it reaches. *)
type offer = { screen : Pool.screen; cost_cents : int; segments : int array }

type brief = {
  budget_cents : int;
  max_per_city : int;
  category : int;
  excluded_venue : string;
  segment_values : int array;  (** what reaching each segment is worth to this advertiser *)
}

type package = {
  screen_ids : int Dynarray.t;
  mutable cost_cents : int;
  mutable value : int;
  mutable segments_covered : int;
  mutable evaluations : int;
}

(** [value] was right when [round] screens had been chosen, and can only have fallen since. *)
type candidate = { offer : offer; value : int; round : int }

let is_better a b =
  let left = a.value * b.offer.cost_cents in
  let right = b.value * a.offer.cost_cents in
  if left <> right then left > right else a.offer.screen.id < b.offer.screen.id

(** A binary heap with the best candidate on top. *)
module Heap = struct
  type t = candidate Dynarray.t

  let rec sift_down (heap : t) i item =
    let left = (2 * i) + 1 in
    let right = left + 1 in
    let size = Dynarray.length heap in
    if left >= size then Dynarray.set heap i item
    else
      let child = if right < size && is_better (Dynarray.get heap right) (Dynarray.get heap left) then right else left in
      let best = Dynarray.get heap child in
      if is_better best item then (
        Dynarray.set heap i best;
        sift_down heap child item)
      else Dynarray.set heap i item

  let rec sift_up (heap : t) i item =
    let parent = (i - 1) / 2 in
    if i > 0 && is_better item (Dynarray.get heap parent) then (
      Dynarray.set heap i (Dynarray.get heap parent);
      sift_up heap parent item)
    else Dynarray.set heap i item

  let of_list candidates : t =
    let heap = Dynarray.of_list candidates in
    for i = (Dynarray.length heap / 2) - 1 downto 0 do
      sift_down heap i (Dynarray.get heap i)
    done;
    heap

  let push heap item =
    Dynarray.add_last heap item;
    sift_up heap (Dynarray.length heap - 1) item

  let pop heap =
    match Dynarray.pop_last_opt heap with
    | Some last when not (Dynarray.is_empty heap) ->
        let top = Dynarray.get heap 0 in
        sift_down heap 0 last;
        Some top
    | last -> last
end

let make_offers pool =
  let cities = Table.create Pool.city_count in
  let number_of city =
    match Table.find_opt cities city with
    | Some number -> number
    | None ->
        let number = Table.length cities in
        Table.replace cities city number;
        number
  in
  let make_offer (screen : Pool.screen) =
    let city = number_of screen.city in
    let rng = Rng.create screen.id in
    let near = List.init 12 (fun _ -> (city * segments_per_city) + Rng.below rng segments_per_city) in
    let travelled = 24 + Rng.below rng 24 in
    let far =
      List.init travelled (fun _ ->
          let u = Rng.float rng in
          Float.to_int (u *. u *. Float.of_int segment_count))
    in
    {
      screen;
      cost_cents = 1 + (screen.floor_cents * screen.weekly_impressions / 1000);
      segments = Array.of_list (List.sort_uniq Int.compare (near @ far));
    }
  in
  List.map make_offer (Array.to_list pool)

let draw_brief rng people =
  let budget_cents = (5 + Rng.below rng 60) * 5_000 in
  let max_per_city = 2 + Rng.below rng 8 in
  let category = Rng.below rng 24 in
  let excluded_venue = Pool.venues.(Rng.below rng 16) in
  let segment_values = Array.map (fun n -> n * Rng.below rng 4) people in
  { budget_cents; max_per_city; category; excluded_venue; segment_values }

let value_of offer segment_values = Array.fold_left (fun value segment -> value + segment_values.(segment)) 0 offer.segments

let build_package brief offers =
  let uncovered = Array.copy brief.segment_values in
  let is_eligible { screen; _ } =
    (screen.blocked_categories lsr brief.category) land 1 = 0 && not (String.equal screen.venue brief.excluded_venue)
  in
  let evaluate round offer = { offer; value = value_of offer uncovered; round } in
  let heap = Heap.of_list (List.map (evaluate 0) (List.filter is_eligible offers)) in
  let chosen_per_city = Table.create 64 in
  let package = { screen_ids = Dynarray.create (); cost_cents = 0; value = 0; segments_covered = 0; evaluations = 0 } in
  let cover segment =
    if uncovered.(segment) > 0 then package.segments_covered <- package.segments_covered + 1;
    uncovered.(segment) <- 0
  in
  let consider { offer; value; round } =
    let city = offer.screen.city in
    let in_city = Option.value (Table.find_opt chosen_per_city city) ~default:0 in
    let chosen = Dynarray.length package.screen_ids in
    if package.cost_cents + offer.cost_cents > brief.budget_cents || in_city >= brief.max_per_city then ()
    else if round < chosen then (
      let fresh = evaluate chosen offer in
      package.evaluations <- package.evaluations + 1;
      if fresh.value > 0 then Heap.push heap fresh)
    else (
      Dynarray.add_last package.screen_ids offer.screen.id;
      package.cost_cents <- package.cost_cents + offer.cost_cents;
      package.value <- package.value + value;
      Table.replace chosen_per_city city (in_city + 1);
      Array.iter cover offer.segments)
  in
  Seq.iter consider (Seq.of_dispenser (fun () -> Heap.pop heap));
  package

let () =
  let offers = make_offers (Pool.make 5_000 3) in
  let people_rng = Rng.create 3 in
  let people = Array.init segment_count (fun _ -> 200 + Rng.below people_rng 5000) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to 24 do
        let package = build_package (draw_brief rng people) offers in
        Dynarray.iter (Hash.add hash) package.screen_ids;
        List.iter (Hash.add hash) [ package.cost_cents; package.value; package.segments_covered; package.evaluations ]
      done;
      Hash.value hash)
