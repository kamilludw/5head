type query = {
  country : string;
  venue_a : string;
  venue_b : string;
  category : int;
  max_floor : int;
  min_impressions : int;
  tag : string;
  portrait : bool;
  page : int;
}

let draw_query rng =
  let country = Pool.countries.(Rng.below rng 12) in
  let venue_a = Pool.venues.(Rng.below rng 16) in
  let venue_b = Pool.venues.(Rng.below rng 16) in
  let category = Rng.below rng 24 in
  let max_floor = 500 + Rng.below rng 1500 in
  let min_impressions = Rng.below rng 100_000 in
  let tag = Pool.tags.(Rng.below rng 32) in
  let portrait = Rng.below rng 2 = 1 in
  let page = Rng.below rng 5 in
  { country; venue_a; venue_b; category; max_floor; min_impressions; tag; portrait; page }

let matches query (s : Pool.screen) =
  (not (String.equal s.country query.country))
  && (not (String.equal s.venue query.venue_a))
  && (not (String.equal s.venue query.venue_b))
  && s.blocked_categories land (1 lsl query.category) = 0
  && s.floor_cents <= query.max_floor
  && s.weekly_impressions >= query.min_impressions
  && (not (List.mem query.tag s.tags))
  && ((not query.portrait) || s.height > s.width)

let busiest_first (a : Pool.screen) (b : Pool.screen) =
  match Int.compare b.weekly_impressions a.weekly_impressions with 0 -> Int.compare a.id b.id | order -> order

let count_by key found =
  let facet = Hashtbl.create 64 in
  List.iter
    (fun screen ->
      let name = key screen in
      Hashtbl.replace facet name (1 + Option.value (Hashtbl.find_opt facet name) ~default:0))
    found;
  facet

let hash_facet hash facet =
  Hashtbl.to_seq facet |> List.of_seq
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  |> List.iter (fun (name, count) ->
         Hash.add_string hash name;
         Hash.add hash count)

let () =
  let pool = Array.to_list (Pool.make 50_000 1) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to 10 do
        let query = draw_query rng in
        let found = List.filter (matches query) pool in
        Hash.add hash (List.length found);
        hash_facet hash (count_by (fun (s : Pool.screen) -> s.country) found);
        hash_facet hash (count_by (fun (s : Pool.screen) -> s.venue) found);
        hash_facet hash (count_by (fun (s : Pool.screen) -> s.city) found);
        List.sort busiest_first found |> List.drop (query.page * 50) |> List.take 50
        |> List.iter (fun (s : Pool.screen) -> Hash.add hash s.id)
      done;
      Hash.value hash)
