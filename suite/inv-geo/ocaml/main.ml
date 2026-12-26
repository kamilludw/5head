let pool_size = 100_000
let searches = 4000
let min_lat = 36.
let min_lon = -10.
let cell_degrees = 0.05
let rows = 600
let columns = 800
let earth_km = 6371.0088
let radian = 0.017453292519943295

(** On the unit sphere. *)
type vector = { x : float; y : float; z : float }

type point = { position : vector; id : int; lat : float; lon : float; floor_cents : int; impressions : int }
type centre = { position : vector; row : int; column : int; cos_lat : float }
type hit = { point : point; distance : float }

let vector_of lat lon =
  let cos_lat = Maths.cos (lat *. radian) in
  { x = cos_lat *. Maths.cos (lon *. radian); y = cos_lat *. Maths.sin (lon *. radian); z = Maths.sin (lat *. radian) }

(** The squared chord; all distances here are, until they are shown. *)
let distance_between a b =
  let dx = a.x -. b.x in
  let dy = a.y -. b.y in
  let dz = a.z -. b.z in
  let dx2 = dx *. dx in
  let dy2 = dy *. dy in
  let dz2 = dz *. dz in
  dx2 +. dy2 +. dz2

let of_km km =
  let chord = 2. *. Maths.sin (km /. (2. *. earth_km)) in
  chord *. chord

let to_km distance =
  let half = Float.sqrt distance /. 2. in
  let square = half *. half in
  let fifth = square *. (3. /. 40.) in
  let third = square *. ((1. /. 6.) +. fifth) in
  2. *. earth_km *. half *. (1. +. third)

let row_of lat = Float.to_int (Float.floor ((lat -. min_lat) /. cell_degrees))
let column_of lon = Float.to_int (Float.floor ((lon -. min_lon) /. cell_degrees))

let point_of (s : Pool.screen) =
  {
    position = vector_of s.lat s.lon;
    id = s.id;
    lat = s.lat;
    lon = s.lon;
    floor_cents = s.floor_cents;
    impressions = s.weekly_impressions;
  }

let centre_at lat lon =
  { position = vector_of lat lon; row = row_of lat; column = column_of lon; cos_lat = Maths.cos (lat *. radian) }

let draw_centre rng points =
  if Rng.below rng 8 = 0 then
    let north = Rng.float rng *. 30. in
    let east = Rng.float rng *. 40. in
    centre_at (min_lat +. north) (min_lon +. east)
  else
    let near = points.(Rng.below rng pool_size) in
    let north = (Rng.float rng -. 0.5) *. 0.1 in
    let east = (Rng.float rng -. 0.5) *. 0.1 in
    centre_at (near.lat +. north) (near.lon +. east)

(** The least distance of any point in this ring or a later one. *)
let ring_distance centre ring =
  if ring < 2 then 0.
  else
    let chord = centre.cos_lat *. Maths.sin (Float.of_int (ring - 1) *. cell_degrees *. radian) in
    chord *. chord

(** Cell [c] holds the points from [starts.(c)] up to [starts.(c + 1)]. *)
type grid = { starts : int array; points : point array }

let make_grid points =
  let cells = Array.map (fun point -> (row_of point.lat * columns) + column_of point.lon) points in
  let starts = Array.make ((rows * columns) + 1) 0 in
  Array.iter (fun cell -> starts.(cell) <- starts.(cell) + 1) cells;
  (* Counts become ends; filling from the back then turns the ends into starts. *)
  for cell = 1 to rows * columns do
    starts.(cell) <- starts.(cell) + starts.(cell - 1)
  done;
  let sorted = Array.copy points in
  for n = Array.length points - 1 downto 0 do
    let at = starts.(cells.(n)) - 1 in
    starts.(cells.(n)) <- at;
    sorted.(at) <- points.(n)
  done;
  { starts; points = sorted }

let visit_cells grid row first last visit =
  for n = grid.starts.((row * columns) + first) to grid.starts.((row * columns) + last + 1) - 1 do
    visit grid.points.(n)
  done

let visit_ring grid centre ring visit =
  let top = centre.row - ring in
  let bottom = centre.row + ring in
  let left = centre.column - ring in
  let right = centre.column + ring in
  for row = Int.max top 0 to Int.min bottom (rows - 1) do
    if row = top || row = bottom then visit_cells grid row (Int.max left 0) (Int.min right (columns - 1)) visit
    else (
      if left >= 0 then visit_cells grid row left left visit;
      if right < columns then visit_cells grid row right right visit)
  done

(** In the order visited. *)
let within grid centre km =
  let limit = of_km km in
  let hits = ref [] in
  let visit (point : point) =
    let distance = distance_between centre.position point.position in
    if distance <= limit then hits := { point; distance } :: !hits
  in
  let rec search ring =
    if ring < columns && ring_distance centre ring <= limit then (
      visit_ring grid centre ring visit;
      search (ring + 1))
  in
  search 0;
  List.rev !hits

(** The nearest points so far, the farthest first. *)
type nearest = { k : int; mutable size : int; mutable hits : hit list }

(** How near a point must be to become one of them. *)
let limit nearest = match nearest.hits with farthest :: _ when nearest.size = nearest.k -> farthest.distance | _ -> infinity

let is_nearer a b =
  match Float.compare a.distance b.distance with 0 -> a.point.id < b.point.id | order -> order < 0

let rec insert hit = function
  | farthest :: rest when is_nearer hit farthest -> farthest :: insert hit rest
  | hits -> hit :: hits

let add nearest hit =
  let hits = insert hit nearest.hits in
  if nearest.size = nearest.k then nearest.hits <- List.tl hits
  else (
    nearest.size <- nearest.size + 1;
    nearest.hits <- hits)

(** The nearest first. *)
let find_nearest grid centre k =
  let nearest = { k; size = 0; hits = [] } in
  let visit (point : point) =
    let distance = distance_between centre.position point.position in
    if distance <= limit nearest then add nearest { point; distance }
  in
  let rec search ring =
    if ring < columns && ring_distance centre ring <= limit nearest then (
      visit_ring grid centre ring visit;
      search (ring + 1))
  in
  search 0;
  List.rev nearest.hits

let () =
  let points = Array.map point_of (Pool.make pool_size 3) in
  let everything = Array.to_list points in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let max_floor = 800 + Rng.below rng 1200 in
      let grid = make_grid (Array.of_list (List.filter (fun point -> point.floor_cents <= max_floor) everything)) in
      for _ = 1 to searches do
        let centre = draw_centre rng points in
        let reach = Rng.float rng *. 4.5 in
        let k = 5 + Rng.below rng 16 in
        let around = within grid centre (0.5 +. reach) in
        Hash.add hash (List.length around);
        Hash.add hash (List.fold_left (fun total hit -> total + hit.point.impressions) 0 around);
        Hash.add_float hash (List.fold_left (fun total hit -> total +. to_km hit.distance) 0. around);
        List.iter
          (fun hit ->
            Hash.add hash hit.point.id;
            Hash.add_float hash (to_km hit.distance))
          (find_nearest grid centre k)
      done;
      Hash.value hash)
