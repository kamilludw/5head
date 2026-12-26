module Table = Hashtbl.Make (String)

let tours = 8
let stops_per_tour = 250
let min_screens = 300
let metres_per_degree = 111_320.
let radian = 0.017453292519943295

(** A screen and its place in metres from the first screen of its city. *)
type stop = { id : int; x : int; y : int }

let to_stops (screens : Pool.screen array) =
  let { Pool.lat = lat0; lon = lon0; _ } = screens.(0) in
  let cos_lat = Maths.cos (lat0 *. radian) in
  let to_stop (screen : Pool.screen) =
    let east = (screen.lon -. lon0) *. metres_per_degree *. cos_lat in
    let north = (screen.lat -. lat0) *. metres_per_degree in
    { id = screen.id; x = Float.to_int (Float.floor (east +. 0.5)); y = Float.to_int (Float.floor (north +. 0.5)) }
  in
  Array.map to_stop screens

(** The cities with enough screens, in the order the pool first mentions them. *)
let make_cities () =
  let by_name = Table.create 128 in
  let cities = Dynarray.create () in
  Array.iter
    (fun (screen : Pool.screen) ->
      match Table.find_opt by_name screen.city with
      | Some city -> Dynarray.add_last city screen
      | None ->
          let city = Dynarray.of_list [ screen ] in
          Table.add by_name screen.city city;
          Dynarray.add_last cities city)
    (Pool.make 20_000 3);
  Dynarray.to_seq cities
  |> Seq.filter (fun city -> Dynarray.length city >= min_screens)
  |> Seq.map (fun city -> to_stops (Dynarray.to_array city))
  |> Array.of_seq

let draw_stops rng city =
  let stops = Array.copy city in
  for n = 0 to stops_per_tour - 1 do
    let other = n + Rng.below rng (Array.length stops - n) in
    let stop = stops.(n) in
    stops.(n) <- stops.(other);
    stops.(other) <- stop
  done;
  Array.sub stops 0 stops_per_tour

let distance a b =
  let dx = Float.of_int (a.x - b.x) in
  let dy = Float.of_int (a.y - b.y) in
  let dx2 = dx *. dx in
  let dy2 = dy *. dy in
  Float.to_int (Float.floor (Float.sqrt (dx2 +. dy2) +. 0.5))

let () =
  let cities = make_cities () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to tours do
        let city = cities.(Rng.below rng (Array.length cities)) in
        let stops = draw_stops rng city in
        let tour = Tour.make (Distances.make stops_per_tour (fun a b -> distance stops.(a) stops.(b))) in
        Hash.add hash (Tour.length tour);
        Tour.improve tour;
        Hash.add hash tour.two_opt_moves;
        Hash.add hash tour.or_opt_moves;
        Hash.add hash (Tour.length tour);
        Array.iter (fun stop -> Hash.add hash stops.(stop).id) tour.order
      done;
      Hash.value hash)
